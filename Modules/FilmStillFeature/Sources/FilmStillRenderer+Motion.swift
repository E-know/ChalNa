import AVFoundation
import CoreImage
import Foundation
import Models

/// 움직이는 인화. 정지 인화와 같은 배치(`PrintComposition`)에 매 프레임의 원본만 바꿔 넣는다.
extension FilmStillRenderer {
    /// 출력 영상에 붙이는 BT.709 태그를 재생기가 해석하는 색 공간.
    /// `CGColorSpace.itur_709` 는 카메라 쪽 전달 함수라 재생 화면과 밝기가 다르다.
    /// 태그에서 만든 색 공간으로 렌더해야 사진 앱에서 정지 인화와 같은 밝기로 보인다.
    static let videoColorSpace: CGColorSpace = {
        let attachments = [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ] as CFDictionary
        return CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue()
            ?? CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    }()

    private struct MotionPage {
        let name: String
        let composition: PrintComposition
        let streams: () throws -> [MotionCellStream]
        let timing: MotionLoopTiming
        let windows: [ClosedRange<Double>?]

        /// 한 바퀴의 프레임 수. 이만큼 인코딩하고 `timing.repeats` 번 이어 붙인다.
        var length: Int { timing.length }
    }

    private struct MotionCell {
        let still: CIImage
        let clip: MotionClip?
        /// 쓸 수 있는 원본 구간과 대표 프레임(프레임 번호).
        let range: Range<Int>
        let key: Int
    }

    func motionPrint(_ request: MotionRequest,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> MotionPrintOutput {
        try Task.checkCancellation()
        // 이전 요청의 파일은 새 요청이 시작될 때 지운다. 화면은 이미 그 결과를 내려놓았다.
        if let previous = motionRequestDirectory { try? FileManager.default.removeItem(at: previous) }
        let directory = motionDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        motionRequestDirectory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let pages = try await motionPages(request)
            let total = Double(max(1, pages.reduce(0) { $0 + $1.length }))
            var done = 0
            var output: [MotionPrintOutput.Page] = []
            for page in pages {
                try Task.checkCancellation()
                let base = done
                let url = directory.appendingPathComponent("\(page.name).mp4")
                let poster = try await writeMotion(page, to: url, in: directory) { frame in
                    progress(Double(base + frame) / total)
                }
                done += page.length
                output.append(.init(url: url, poster: poster, period: page.length))
            }
            try Task.checkCancellation()
            return MotionPrintOutput(pages: output, windows: pages.flatMap(\.windows))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            if motionRequestDirectory == directory { motionRequestDirectory = nil }
            throw error
        }
    }

    // MARK: - 배치

    private func motionPages(_ request: MotionRequest) async throws -> [MotionPage] {
        switch request.layout {
        case let .single(key, framing):
            let cells = try await motionCells(keys: [key], clips: request.clips)
            let composition = try fullFrameComposition(cells[0].still, format: request.format, grade: request.grade,
                                                       cover: request.cover, framing: framing)
            return [page("ChalNa", composition: composition, cells: cells)]

        case let .strip(strip):
            let cells = try await motionCells(keys: strip.frames.map(\.seconds), clips: request.clips)
            let composition = try stripComposition(cells.map(\.still), strip: strip, format: request.format,
                                                   grade: request.grade, cover: request.cover)
            return [page("ChalNa", composition: composition, cells: cells)]

        case let .series(strip, framings):
            let keys = strip.frames.map(\.seconds)
            let cells = try await motionCells(keys: keys, clips: request.clips)
            return try cells.enumerated().map { index, cell in
                var framing = PrintFraming()
                if case .photos = input, !framings.isEmpty {
                    guard let source = Int(exactly: keys[index]), framings.indices.contains(source)
                    else { throw CocoaError(.coderInvalidValue) }
                    framing = framings[source]
                }
                let composition = try fullFrameComposition(cell.still, format: request.format,
                                                           grade: strip.frames[index].grade ?? request.grade,
                                                           cover: request.cover, framing: framing,
                                                           page: index + 1, pageCount: keys.count)
                return page(String(format: "ChalNa-%02d", index + 1), composition: composition, cells: [cell],
                            firstSlot: index)
            }
        }
    }

    /// 한 장의 칸들이 저마다의 주기로 반복하도록 계획한다. 영상 한 바퀴는 주기들의 최소공배수다.
    /// 반복할 영상이 없는 칸(일반 사진, 너무 짧은 장면)은 한 바퀴를 나누어떨어지게 하는 주기로 천천히
    /// 확대했다 돌아온다. 그런 칸만 있으면 주기는 3초다.
    /// `firstSlot` 은 첫 칸의 확대 기준점 순서다. 연작은 장마다 한 칸이라 장 순서를 넘긴다.
    private func page(_ name: String, composition: PrintComposition, cells: [MotionCell],
                      firstSlot: Int = 0) -> MotionPage {
        let timing = MotionLoop.timing(longest: cells.map { cell in
            cell.clip == nil ? nil : MotionLoop.period(available: cell.range.count)
        })
        let plans = zip(cells, timing.periods).map { cell, period -> MotionLoopPlan? in
            guard cell.clip != nil, let period else { return nil }
            return MotionLoop.plan(range: cell.range, key: cell.key, period: period)
        }
        let drifts = zip(plans, composition.cells).enumerated().map { slot, pair -> MotionDrift? in
            let (plan, cell) = pair
            guard plan == nil else { return nil }
            let visible = cell.visible.isEmpty || cell.visible.isNull ? cell.reference : cell.visible
            return MotionDrift(visible: visible, slot: firstSlot + slot, period: timing.driftPeriod)
        }
        let fps = Double(MotionLoop.fps)
        let windows = zip(cells, plans).map { cell, plan -> ClosedRange<Double>? in
            guard let plan, case .movie = input else { return nil }
            return Double(plan.windowRange.lowerBound) / fps...Double(plan.windowRange.upperBound) / fps
        }
        return MotionPage(
            name: name, composition: composition,
            streams: {
                cells.indices.map {
                    MotionCellStream(still: cells[$0].still, clip: cells[$0].clip, plan: plans[$0], drift: drifts[$0])
                }
            },
            timing: timing,
            windows: windows
        )
    }

    private func motionCells(keys: [Double], clips: [URL?]) async throws -> [MotionCell] {
        switch input {
        case let .photos(photos):
            var cells: [MotionCell] = []
            for key in keys {
                let still = sourceImage(try photo(photos, at: key))
                guard let index = Int(exactly: key), clips.indices.contains(index), let url = clips[index] else {
                    cells.append(MotionCell(still: still, clip: nil, range: 0..<0, key: 0))
                    continue
                }
                let clip = try await Self.livePhotoClip(url)
                let time = await Self.stillImageTime(clip.asset).map { ($0 - clip.origin).seconds }
                let key = MotionClip.frameIndex(seconds: time ?? Double(clip.frameCount) / 2 / Double(MotionLoop.fps),
                                                frameCount: clip.frameCount)
                cells.append(MotionCell(still: still, clip: clip, range: 0..<clip.frameCount, key: key))
            }
            return cells

        case .movie:
            let frames = try await self.frames(at: Array(Set(keys)))
            let clip = try await filmClip()
            var ranges: [Int: Range<Int>] = [:]
            var cells: [MotionCell] = []
            for seconds in keys {
                try Task.checkCancellation()
                guard let frame = frames[seconds] else { throw CocoaError(.fileReadCorruptFile) }
                let key = MotionClip.frameIndex(seconds: seconds, frameCount: clip.frameCount)
                let range = try ranges[key] ?? sceneRange(clip, key: key)
                ranges[key] = range
                cells.append(MotionCell(still: sourceImage(frame), clip: clip, range: range, key: key))
            }
            return cells
        }
    }

    private func filmClip() async throws -> MotionClip {
        let video = try await playableVideo()
        guard let track = try await video.asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let transform = try await track.load(.preferredTransform)
        return MotionClip(asset: video.asset, track: track, origin: video.range.start,
                          orientation: MotionClip.orientation(transform), feedMargins: video.hasFeedMargins,
                          frameCount: MotionClip.frameCount(duration: video.range.duration))
    }

    static func livePhotoClip(_ url: URL) async throws -> MotionClip {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let range = try await track.load(.timeRange)
        let transform = try await track.load(.preferredTransform)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return MotionClip(asset: asset, track: track, origin: range.start,
                          orientation: MotionClip.orientation(transform), feedMargins: false,
                          frameCount: MotionClip.frameCount(duration: range.duration))
    }

    /// Live Photo의 대표 사진 시각. 쌍 영상의 timed metadata 트랙에 기록돼 있다.
    static func stillImageTime(_ asset: AVURLAsset) async -> CMTime? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .metadata) else { return nil }
        let identifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.still-image-time")
        for track in tracks {
            guard let reader = try? AVAssetReader(asset: asset) else { continue }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
            guard reader.startReading() else { continue }
            while let group = adaptor.nextTimedMetadataGroup() {
                if group.items.contains(where: { $0.identifier == identifier }) {
                    reader.cancelReading()
                    return group.timeRange.start
                }
            }
        }
        return nil
    }

    /// 대표 프레임 주변을 작게 읽어 장면 전환 사이의 구간을 찾는다.
    private func sceneRange(_ clip: MotionClip, key: Int) throws -> Range<Int> {
        let search = MotionRangeFinder.searchRange(key: key, limit: 0..<clip.frameCount)
        guard search.count > 1 else { return search }
        let reader = try MotionFrameReader(clip: clip, frames: search)
        var previous: [UInt8]?
        var changes: [Double] = []
        for index in search {
            try Task.checkCancellation()
            let pixels = try autoreleasepool { try thumbnailPixels(reader.frame(index)) }
            if let previous { changes.append(MotionRangeFinder.changedFraction(previous, pixels)) }
            previous = pixels
        }
        return MotionRangeFinder.range(changes: changes, start: search.lowerBound, key: key)
    }

    private func thumbnailPixels(_ image: CIImage) throws -> [UInt8] {
        let width = 68, height = 120
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / image.extent.width, y: CGFloat(height) / image.extent.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        context.render(scaled, toBitmap: &pixels, rowBytes: width * 4,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: colorSpace)
        return pixels
    }

    // MARK: - 쓰기

    /// 한 바퀴를 인코딩하고 같은 구간을 이어 붙인다. 이어 붙이기에 실패하면 전체를 다시 렌더한다.
    private func writeMotion(_ page: MotionPage, to url: URL, in directory: URL,
                             progress: @escaping (Int) -> Void) async throws -> Data {
        let repeats = page.timing.repeats
        let cycleURL = repeats == 1 ? url : directory.appendingPathComponent("\(page.name)-cycle.mp4")
        defer { if cycleURL != url { try? FileManager.default.removeItem(at: cycleURL) } }
        let poster = try await encode(page, repeats: 1, to: cycleURL, progress: progress)
        if repeats > 1 {
            do {
                try await repeatLoop(cycleURL, length: page.length, count: repeats, to: url)
            } catch {
                try Task.checkCancellation()
                try? FileManager.default.removeItem(at: url)
                _ = try await encode(page, repeats: repeats, to: url) { _ in }
            }
        }
        #if DEBUG
        writeInspectionLayout(page, poster: poster, next: url)
        #endif
        return poster
    }

    private func encode(_ page: MotionPage, repeats: Int, to url: URL,
                        progress: @escaping (Int) -> Void) async throws -> Data {
        let canvas = page.composition.canvas
        let width = Int(canvas.width), height = Int(canvas.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoExpectedSourceFrameRateKey: MotionLoop.fps,
                // 한 바퀴마다 키프레임으로 시작해야 재인코딩 없이 이어 붙일 수 있다.
                AVVideoMaxKeyFrameIntervalKey: page.length,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw CocoaError(.coderInvalidValue) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw CocoaError(.coderInvalidValue) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        var complete = false
        defer {
            if !complete {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
            }
        }
        writer.startSession(atSourceTime: .zero)
        // 덮이지 않는 픽셀이 없도록 검정 위에 합성한다. 정지 인화는 항상 캔버스 전체를 덮는다.
        let base = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        var poster: Data?
        var frameNumber = 0
        for _ in 0..<repeats {
            let streams = try page.streams()
            for index in 0..<page.length {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                let buffer: CVPixelBuffer = try autoreleasepool {
                    let image = try page.composition.image(streams.map { try $0.next() }).composited(over: base)
                    if poster == nil {
                        poster = try context.filmJPEG(image, colorSpace: colorSpace, quality: 0.95)
                    }
                    var pixels: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels) == kCVReturnSuccess, let pixels
                    else { throw CocoaError(.fileWriteUnknown) }
                    // 파일에 BT.709로 표시하므로 그 색 공간으로 렌더해야 재생할 때 정지 인화와 같은 밝기가 된다.
                    context.render(image, to: pixels, bounds: canvas, colorSpace: Self.videoColorSpace)
                    return pixels
                }
                let time = CMTime(value: CMTimeValue(frameNumber), timescale: CMTimeScale(MotionLoop.fps))
                guard adaptor.append(buffer, withPresentationTime: time) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                frameNumber += 1
                if repeats == 1 { progress(index + 1) }
            }
        }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameNumber), timescale: CMTimeScale(MotionLoop.fps)))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed, let poster else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        complete = true
        return poster
    }

    /// 재인코딩 없이 한 바퀴를 `count` 번 이어 붙인다.
    private func repeatLoop(_ cycleURL: URL, length: Int, count: Int, to url: URL) async throws {
        let cycle = AVURLAsset(url: cycleURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let source = try await cycle.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CocoaError(.fileWriteUnknown) }
        let duration = CMTime(value: CMTimeValue(length), timescale: CMTimeScale(MotionLoop.fps))
        for index in 0..<count {
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source,
                                      at: CMTimeMultiply(duration, multiplier: Int32(index)))
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw CocoaError(.fileWriteUnknown) }
        try await session.export(to: url, as: .mp4)
    }

    #if DEBUG
    /// scripts/motion-print-inspect.swift 가 칸 좌표를 손으로 받지 않도록 영상 옆에 배치를 남긴다.
    private func writeInspectionLayout(_ page: MotionPage, poster: Data, next url: URL) {
        let name = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        let height = page.composition.canvas.height
        let streams = (try? page.streams()) ?? []
        let fps = Double(MotionLoop.fps)
        let cells = zip(zip(page.composition.cells, streams), page.timing.cellPeriods)
            .compactMap { pair, period -> (rect: [Double], period: Double)? in
                let (cell, stream) = pair
                guard stream.moves else { return nil }
                let rect = cell.movingRect
                return ([rect.minX, height - rect.maxY, rect.width, rect.height].map(Double.init), Double(period) / fps)
            }
        let layout: [String: Any] = [
            "moving": cells.map(\.rect),
            // 칸마다 자기 주기로 반복한다. 영상 전체는 `period`(최소공배수)마다 처음으로 돌아온다.
            "cellPeriods": cells.map(\.period),
            "period": Double(page.length) / fps,
            "still": "\(name).poster.jpg",
            "windows": page.windows.map { window in window.map { [$0.lowerBound, $0.upperBound] } ?? [] },
        ]
        try? poster.write(to: folder.appendingPathComponent("\(name).poster.jpg"))
        if let data = try? JSONSerialization.data(withJSONObject: layout, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent("\(name).layout.json"))
        }
    }
    #endif
}
