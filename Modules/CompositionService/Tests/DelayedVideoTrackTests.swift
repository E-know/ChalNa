import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
@testable import CompositionService

struct DelayedVideoTrackTests {
    @Test func videoStartAppliedOnceToEachSceneAndItsSound() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await makeSource(in: directory)
        let input = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        // MOV의 첫 빈 편집 구간까지 timeRange에 포함하는 시스템에서도 실제 샘플 구간을 검사한다.
        let tracks = try await input.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let segments = try await track.load(.segments).filter { !$0.isEmpty }
        let first = try #require(segments.first)
        let last = try #require(segments.last)
        let video = CMTimeRange(start: first.timeMapping.target.start, end: last.timeMapping.target.end)
        let audio = try await trackRange(.audio, in: input)
        // 시작점이 0으로 이동되거나 소리 꼬리가 잘린 자료로는 이 회귀를 검출할 수 없다.
        try #require(abs(video.start.seconds - 0.02) < 0.001)
        try #require(abs(video.duration.seconds - 1) < 0.001)
        try #require(audio.start == .zero && audio.end.seconds > 1.19)

        let full = (0..<10).map { _ in
            Clip(kind: .video, capturedAt: .distantPast, duration: video.duration.seconds,
                 preset: .jejuSea, videoURL: source, hasCaptureDate: false, sourceStart: video.start.seconds)
        }
        var trimmed = full
        for index in trimmed.indices { trimmed[index].setTrimRange(0.2...0.7) }
        // 영상의 0.2초부터 밝아진다. 원본 파일의 0.2초는 아직 어두운 직전 프레임이다.
        let preview = await AVFoundationCompositionService().firstFrame(
            clip: trimmed[0], rotations: [:], transforms: [:], clipLabels: [:],
            lyrics: nil, aspect: .story, stamp: .hidden
        )
        let jpeg = try #require(preview)
        let decoder = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(decoder, 0, nil))
        #expect(try brightness(image) > 180)

        // 원본의 0.32~0.52초에 있는 소리의 중심은 전체 장면에서는 0.40초, 자른 장면에서는 0.20초다.
        try await verifyExport(full, duration: 10, soundCenter: 0.4)
        try await verifyExport(trimmed, duration: 5, soundCenter: 0.2)
        try await verifyExport([trimmed[0]], duration: 0.5, soundCenter: nil)
    }

    private func verifyExport(_ clips: [Clip], duration: Double, soundCenter: Double?) async throws {
        let output = FilmVideoOutput(resolution: .hd, stamp: .hidden, audio: soundCenter == nil ? .muted : .original)
        let events = AVFoundationCompositionService().export(
            clips: clips, rotations: [:], transforms: [:], clipLabels: [:], output: output
        )
        var files = [URL]()
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        for await event in events {
            switch event {
            case .completed(let file): files.append(file)
            case .failed(let message): Issue.record("지연된 영상 트랙 합성 실패 \(message)")
            case .progress: break
            }
        }
        try #require(files.count == 1)
        let movie = AVURLAsset(url: files[0])
        let length = try await movie.load(.duration)
        let video = try await trackRange(.video, in: movie)
        #expect(abs(length.seconds - duration) <= 1.0 / 30)
        #expect(video.start == .zero && abs(video.duration.seconds - duration) <= 1.0 / 30)

        // 마지막 장면까지 색 전환 위치가 유지돼야 한다. 첫 프레임만 확인하면 누적 오차를 놓친다.
        let step = duration / Double(clips.count)
        let generator = AVAssetImageGenerator(asset: movie)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let starts = clips.count > 1 ? [0.0, duration - step] : [0.0]
        for start in starts {
            for offset in [0.1, 0.3] {
                let time = CMTime(seconds: start + offset, preferredTimescale: 600)
                let frame = try await generator.image(at: time).image
                let value = try brightness(frame)
                #expect(step == 1 && offset == 0.1 ? value < 70 : value > 180)
            }
        }
        let tracks = try await movie.loadTracks(withMediaType: .audio)
        guard let soundCenter else {
            #expect(tracks.isEmpty)
            return
        }
        try #require(tracks.count == 1)
        try checkPulses(movie, track: tracks[0], count: clips.count, step: step, center: soundCenter)
    }

    private func trackRange(_ type: AVMediaType, in movie: AVURLAsset) async throws -> CMTimeRange {
        let tracks = try await movie.loadTracks(withMediaType: type)
        let track = try #require(tracks.first)
        return try await track.load(.timeRange)
    }

    private func brightness(_ image: CGImage) throws -> UInt8 {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try #require(context.data)
        return pixel.load(as: UInt8.self)
    }

    /// 재생 시각에 따른 각 장면의 소리 에너지 중심. AAC의 미세한 시작·끝 번짐은 허용한다.
    private func checkPulses(_ movie: AVURLAsset, track: AVAssetTrack, count: Int,
                             step: Double, center: Double) throws {
        let reader = try AVAssetReader(asset: movie)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        try #require(reader.startReading())
        var energy = [Double](repeating: 0, count: count)
        var moment = energy
        while let sample = output.copyNextSampleBuffer() {
            guard let data = sample.dataBuffer, data.dataLength > 0 else { continue }
            let format = try #require(CMSampleBufferGetFormatDescription(sample))
            let stream = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee
            let rate = stream.mSampleRate
            let channels = Int(stream.mChannelsPerFrame)
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            try #require(pts.isFinite && rate > 0 && channels > 0)
            let length = data.dataLength
            try #require(length.isMultiple(of: channels * MemoryLayout<Float>.stride))
            var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.stride)
            let status = values.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            try #require(status == noErr)
            for frame in 0..<(values.count / channels) {
                let time = pts + Double(frame) / rate
                guard time >= 0, time < Double(count) * step else { continue }
                let index = Int(time / step)
                let amplitude = Double(values[frame * channels])
                let weight = amplitude * amplitude / rate
                energy[index] += weight
                moment[index] += weight * (time - Double(index) * step)
            }
        }
        if let error = reader.error { throw error }
        try #require(reader.status == .completed)
        for index in 0..<count {
            try #require(energy[index] > 0.008, "\(index + 1)번째 장면에 소리가 없습니다.")
            let actual = moment[index] / energy[index]
            #expect(abs(actual - center) < 0.012, "\(index + 1)번째 장면의 소리 중심 \(actual)초")
        }
    }

    /// 실제 파일 시간을 고정하기 위해 소리 트랙을 0초부터 두고, 영상은 20ms 뒤에 넣는다.
    private func makeSource(in directory: URL) async throws -> URL {
        let video = directory.appendingPathComponent("picture.mov")
        let audio = directory.appendingPathComponent("tone.wav")
        let source = directory.appendingPathComponent("delayed.mov")
        try await writeFrames(to: video)
        try writeTone(to: audio)
        let composition = AVMutableComposition()
        for (url, type) in [(audio, AVMediaType.audio), (video, AVMediaType.video)] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: type)
            let track = try #require(tracks.first)
            let target = try #require(composition.addMutableTrack(
                withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid
            ))
            let start = type == .audio ? CMTime.zero : CMTime(value: 12, timescale: 600)
            let range = try await track.load(.timeRange)
            try target.insertTimeRange(range, of: track, at: start)
        }
        let muxer = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await muxer.export(to: source, as: .mov)
        return source
    }

    private func writeTone(to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 57_600))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        let channel = channels[0]
        for index in 0..<Int(buffer.frameLength) {
            let time = Double(index) / 48_000
            // 영상 바깥쪽의 소리는 출력에 들어가면 안 된다.
            let audible = time < 0.02 || (0.32..<0.52).contains(time) || time >= 1.02
            channel[index] = audible ? Float(0.5 * sin(2 * .pi * 500 * time)) : 0
        }
        try file.write(from: buffer)
    }

    private func writeFrames(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 144, AVVideoHeightKey: 256,
            AVVideoCompressionPropertiesKey: [
                AVVideoAllowFrameReorderingKey: false, AVVideoMaxKeyFrameIntervalKey: 1
            ] as [String: Any]
        ])
        input.mediaTimeScale = 600
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 144, kCVPixelBufferHeightKey as String: 256
        ])
        writer.add(input)
        try #require(writer.startWriting())
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        for frame in 0..<50 {
            while !input.isReadyForMoreMediaData {
                try #require(writer.status == .writing)
                try await Task.sleep(for: .milliseconds(1))
            }
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            try #require(status == kCVReturnSuccess)
            let pixels = try #require(buffer)
            do {
                CVPixelBufferLockBaseAddress(pixels, [])
                defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
                let base = try #require(CVPixelBufferGetBaseAddress(pixels))
                let count = CVPixelBufferGetBytesPerRow(pixels) * CVPixelBufferGetHeight(pixels) / 4
                base.assumingMemoryBound(to: UInt32.self)
                    .initialize(repeating: frame < 10 ? 0xff000000 : 0xffffffff, count: count)
            }
            let pts = CMTime(value: Int64(frame), timescale: 50)
            try #require(adaptor.append(pixels, withPresentationTime: pts))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        try #require(writer.status == .completed)
    }
}
