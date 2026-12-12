import Foundation
import CoreGraphics
import ImageIO
import AVFoundation
import Testing
import Models
@testable import CompositionService

/// 커스텀 컴포지터(`ChalNaVideoCompositor`)가 시뮬레이터에서 실제로 동작하고,
/// 좌표(상하/좌우 뒤집힘) 수학이 맞는지 픽셀 단위로 검증한다.
struct CompositorRenderTests {

    @Test func rejectsMissingOrDamagedMiddleClipInsteadOfProducingAPartialFilm() async throws {
        let source = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1, fps: 30)
        defer { try? FileManager.default.removeItem(at: source) }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let damaged = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        try Data("corrupt".utf8).write(to: damaged)
        defer { try? FileManager.default.removeItem(at: damaged) }

        func clip(_ url: URL?, duration: Double = 1) -> Clip {
            Clip(kind: .video, capturedAt: Date(), duration: duration, preset: .jejuSea, videoURL: url)
        }
        var outside = clip(source, duration: 2)
        outside.setTrimRange(1.2...1.9)
        var truncated = clip(source, duration: 2)
        truncated.setTrimRange(0.7...1.5)

        for invalid in [clip(nil), clip(missing), clip(damaged), clip(source, duration: 0), outside, truncated] {
            await expectFailure([clip(source), invalid, clip(source)], error: .unavailableClip(number: 2))
        }
        await expectFailure([clip(nil)], error: .unavailableClip(number: 1))
        await expectFailure([], error: .noVideoClips)
    }

    @Test func rejectsAnAudioOnlyAsset() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData?[0].initialize(repeating: 0, count: Int(buffer.frameLength))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let audio = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        try #require(!audio.isEmpty)
        let clip = Clip(kind: .video, capturedAt: Date(), duration: 1, preset: .jejuSea, videoURL: url)
        await expectFailure([clip], error: .unavailableClip(number: 1))
    }

    private func expectFailure(_ clips: [Clip], error: ExportError, aspect: FilmOutputAspect = .story) async {
        let stream = AVFoundationCompositionService().export(clips: clips, rotations: [:], transforms: [:],
                                                              clipLabels: [:], resolution: .fullHD, aspect: aspect)
        var failures: [String] = []
        for await event in stream {
            switch event {
            case .failed(let message): failures.append(message)
            case .completed(let url):
                try? FileManager.default.removeItem(at: url)
                Issue.record("An invalid clip produced a movie")
            case .progress: Issue.record("Export started before all inputs were validated")
            }
        }
        #expect(failures == [error.localizedDescription])
    }

    @Test func firstFrameUsesTrimmedAndRotatedSceneAtBothAspects() async throws {
        let url = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1, fps: 30, markEdgesFrom: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        var clip = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .jejuSea, videoURL: url)
        clip.setTrimRange(0.5...1)
        let service: any FilmComposing = AVFoundationCompositionService()
        for aspect in FilmOutputAspect.allCases {
            let preview = await service.firstFrame(clip: clip, rotations: [clip.id: .r180], transforms: [:],
                                                   clipLabels: [:], lyrics: nil, aspect: aspect, grade: .init())
            let data = try #require(preview)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 720)
            #expect(image.height == (aspect == .feed ? 900 : 1280))
            let sampler = try PixelSampler(cgImage: image, width: image.width, height: image.height)
            // 영상 후반부의 아래쪽에만 있던 청록색 띠가 180° 회전으로 위에 놓인다.
            let top = sampler.rgb(x: image.width / 4, y: image.height / 24)
            #expect(top.g > 170 && top.b > 170 && top.r < 80)
            if aspect == .feed {
                let left = sampler.rgb(x: 10, y: image.height / 24)
                #expect(left.r > 170 && left.g > 170 && left.b < 80)
            }
        }
        let validClip = clip
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await service.firstFrame(clip: validClip, rotations: [:], transforms: [:],
                                            clipLabels: [:], lyrics: nil, aspect: .feed, grade: .init())
        }
        #expect(await cancelled.value == nil)
        let missing = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .jejuSea)
        let invalid = await service.firstFrame(clip: missing, rotations: [:], transforms: [:],
                                               clipLabels: [:], lyrics: nil, aspect: .feed, grade: .init())
        #expect(invalid == nil)
        await expectFailure([clip, missing], error: .unavailableClip(number: 2), aspect: .feed)
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases)
    func trimmedSilentClipsPreserveBothScenesAndDuration(aspect: FilmOutputAspect) async throws {
        let source = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1, fps: 30)
        defer { try? FileManager.default.removeItem(at: source) }
        var first = Clip(kind: .video, capturedAt: Date(), duration: 1, preset: .jejuSea, videoURL: source)
        var second = Clip(kind: .live, capturedAt: Date(), duration: 1, preset: .jejuSea, videoURL: source)
        first.setTrimRange(0.2...0.7)
        second.setTrimRange(0.4...1)
        // 서비스 인스턴스는 작업이 끝날 때까지 스트림 쪽에서 보관해야 한다.
        let stream = AVFoundationCompositionService().export(
            clips: [first, second], rotations: [second.id: .r180], transforms: [:], clipLabels: [:],
            resolution: .hd, aspect: aspect
        )
        var outputs: [URL] = []
        defer { for url in outputs { try? FileManager.default.removeItem(at: url) } }
        for await event in stream {
            switch event {
            case .completed(let url): outputs.append(url)
            case .failed(let message): Issue.record("Silent film failed: \(message)")
            case .progress: break
            }
        }
        #expect(outputs.count == 1)
        let url = try #require(outputs.first)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        #expect(abs(duration.seconds - (first.duration + second.duration)) <= 1.0 / 30)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.isEmpty)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for (time, clip) in [(0.2, first), (0.8, second)] {
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            let sampler = try PixelSampler(cgImage: image, width: image.width, height: image.height)
            let canvas = FilmOutputResolution.hd.renderSize
            expectClearOfAutoLabelStamp([(Int(canvas.width / 4), Int(canvas.height / 4))],
                                        renderSize: canvas, capturedAt: clip.capturedAt)
            let x = image.width / 2 - Int(CGFloat(image.height) * 9 / 16 / 4)
            let pixel = sampler.rgb(x: x, y: image.height / 4)
            // 같은 좌상단 지점이 첫 장면에서는 빨강, 반 바퀴 회전한 다음 장면에서는 노랑이다.
            #expect(pixel.r > 150 && pixel.b < 120)
            #expect(clip.id == first.id ? pixel.g < 120 : pixel.g > 150)
        }
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases)
    func colorMatchesPreviewAndBothClipsWithoutTintingTextOrMargins(aspect: FilmOutputAspect) async throws {
        // 좌상·우하 회색은 중간톤의 색 변화를, 나머지 초록·파랑은 회전과 은염 처리를 구분한다.
        let url = try await makeQuadrantVideo(width: 320, height: 180, seconds: 0.5, fps: 30, grayDiagonal: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = Clip(kind: .video, capturedAt: .now, duration: 0.5, preset: .jejuSea, videoURL: url)
        let second = Clip(kind: .live, capturedAt: first.capturedAt, duration: 0.5, preset: .jejuSea, videoURL: url)
        let rotations = [second.id: ClipRotation.r180]
        let framing = ClipTransform(scale: 0.5, offset: .zero)
        let transforms = [first.id: framing, second.id: framing]
        let label = ClipLabel(text: "I", sizeFraction: 0.055, position: CGPoint(x: 0.12, y: 0.11))
        let labels = [first.id: label, second.id: label]
        let track = try #require(LyricsTrack(id: 1, title: "Test", artist: "Test", album: "",
                                              duration: 2, syncedLyrics: "[00:00.00] FILM"))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 0))
        let service: any FilmComposing = AVFoundationCompositionService()
        let grades = [FilmGrade(), FilmGrade(style: .sunset, intensity: 0), FilmGrade(style: .sunset),
                      FilmGrade(style: .tide), FilmGrade(style: .silver)]
        var original: [Int] = []
        for grade in grades {
            let output = FilmVideoOutput(resolution: .hd, aspect: aspect, grade: grade)
            let preview = await service.firstFrame(clip: first, rotations: rotations, transforms: transforms,
                                                   clipLabels: labels, lyrics: lyrics, aspect: aspect, grade: grade)
            let data = try #require(preview)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let poster = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let previewColors = try checkGrade(poster, output: output, date: first.capturedAt, rotated: false)

            let events = service.export(clips: [first, second], rotations: rotations, transforms: transforms,
                                        clipLabels: labels, lyrics: lyrics, output: output)
            var files: [URL] = []
            defer { for file in files { try? FileManager.default.removeItem(at: file) } }
            for await event in events {
                switch event {
                case .completed(let file): files.append(file)
                case .failed(let message): Issue.record("Color export failed: \(message)")
                case .progress: break
                }
            }
            try #require(files.count == 1)
            let movie = AVURLAsset(url: files[0])
            let duration = try await movie.load(.duration)
            #expect(abs(duration.seconds - 1) <= 1.0 / 30)
            let audio = try await movie.loadTracks(withMediaType: .audio)
            #expect(audio.isEmpty)
            let tracks = try await movie.loadTracks(withMediaType: .video)
            let video = try #require(tracks.first)
            let reader = try AVAssetReader(asset: movie)
            let samples = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
            reader.add(samples)
            try #require(reader.startReading())
            var frameCount = 0
            while let sample = samples.copyNextSampleBuffer() { frameCount += CMSampleBufferGetNumSamples(sample) }
            #expect(frameCount == 30)

            let generator = AVAssetImageGenerator(asset: movie)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let frame = try await generator.image(at: .zero).image
            let colors = try checkGrade(frame, output: output, date: first.capturedAt, rotated: false)
            #expect(zip(previewColors, colors).allSatisfy { abs($0 - $1) <= 16 })
            if grade.style == .original { original = colors }
            if grade.intensity == 0 {
                #expect(original.count == colors.count)
                #expect(zip(original, colors).allSatisfy { abs($0 - $1) <= 4 })
            }
            let last = try await generator.image(at: CMTime(value: 29, timescale: 30)).image
            _ = try checkGrade(last, output: output, date: second.capturedAt, rotated: true)
        }
    }

    private func checkGrade(_ image: CGImage, output: FilmVideoOutput, date: Date, rotated: Bool) throws -> [Int] {
        let canvas = output.resolution.renderSize
        let size = output.resolution.outputSize(for: output.aspect)
        try #require(image.width == Int(size.width) && image.height == Int(size.height))
        let sample = try PixelSampler(cgImage: image, width: image.width, height: image.height)
        let y = image.height * 3 / 8
        let gray = sample.rgb(x: image.width / 3, y: y)
        let color = sample.rgb(x: image.width * 2 / 3, y: y)
        let style: FilmPrint = output.grade.intensity == 0 ? .original : output.grade.style
        switch style {
        case .original: #expect(abs(gray.r - gray.b) < 10)
        case .sunset: #expect(gray.r > gray.b + 20)
        case .tide: #expect(gray.b > gray.r + 20)
        case .silver:
            #expect(max(color.r, color.g, color.b) - min(color.r, color.g, color.b) < 12)
            #expect(rotated ? color.g < 135 : color.g > 160)
        }
        if style != .silver { #expect(rotated ? color.b > color.g + 100 : color.g > color.b + 100) }
        if output.aspect == .feed {
            let side = sample.rgb(x: 20, y: y)
            #expect(abs(side.r - gray.r) < 12 && abs(side.b - gray.b) < 12)
        }

        // 축소한 영상의 검정 여백에 놓인 자막·시각·가사는 색감과 무관하게 무채색이다.
        let black = sample.rgb(x: image.width / 2, y: image.height / 10)
        #expect(max(black.r, black.g, black.b) < 9)
        let scale = size.height / canvas.height
        let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: size.width * (1 - scale) / 2, ty: 0)
        let lyric = try #require(LyricsStamp(text: "FILM", renderSize: canvas))
        let stamp = LabelText.stampRect(renderSize: canvas, capturedAt: date)
        for rect in [CGRect(x: 10, y: 60, width: 160, height: 160), lyric.frame, stamp] {
            let region = rect.applying(fit).integral
            var neutral = 0
            for row in Int(region.minY)..<Int(region.maxY) {
                for column in Int(region.minX)..<Int(region.maxX) {
                    let p = sample.rgb(x: column, y: row)
                    let low = min(p.r, p.g, p.b)
                    if low > 150 && max(p.r, p.g, p.b) - low < 15 { neutral += 1 }
                }
            }
            #expect(neutral > 50)
        }
        return [gray.r, gray.g, gray.b, color.r, color.g, color.b]
    }

    @Test(.serialized, arguments: [FilmGrade(), FilmGrade(style: .silver, intensity: 75)])
    func feedKeepsTheTrimmedAudioAndVideoOnTheSameClock(grade: FilmGrade) async throws {
        let video = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1, fps: 30)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { for file in [video, source] { try? FileManager.default.removeItem(at: file) } }
        try await attachTone(to: video, destination: source, offset: 0, duration: 1, pulse: 0.25..<0.55)

        var clip = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .jejuSea, videoURL: source)
        clip.setTrimRange(0.3...0.8)
        let output = FilmVideoOutput(resolution: .hd, aspect: .feed, grade: grade)
        let stream = AVFoundationCompositionService().export(clips: [clip], rotations: [:], transforms: [:],
                                                             clipLabels: [:], output: output)
        var outputs: [URL] = []
        defer { for file in outputs { try? FileManager.default.removeItem(at: file) } }
        for await event in stream {
            switch event {
            case .completed(let url): outputs.append(url)
            case .failed(let message): Issue.record("Feed export failed: \(message)")
            case .progress: break
            }
        }
        #expect(outputs.count == 1)
        let movie = AVURLAsset(url: try #require(outputs.first))
        let duration = try await movie.load(.duration)
        #expect(abs(duration.seconds - 0.5) <= 1.0 / 30)
        let tracks = try await movie.loadTracks(withMediaType: .audio)
        #expect(tracks.count == 1)
        let track = try #require(tracks.first)
        // 트림하지 않은 원본에서는 두 구간의 소리와 무음이 정반대다.
        let levels = try audioRMS(movie, track: track, at: [0.05, 0.35])
        #expect(levels[0] > 0.1)
        #expect(levels[1] < 0.01)
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases)
    func filmSoundPreservesTrimsGapsAndVideoAtEveryLevel(aspect: FilmOutputAspect) async throws {
        let video = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1.5, fps: 30)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { for file in [video, source] { try? FileManager.default.removeItem(at: file) } }
        // 영상 1.5초 중 0.3~0.9초에만 별도의 스테레오 트랙이 있다.
        try await attachTone(to: video, destination: source, offset: 0.3, duration: 0.6, pulse: 0..<1, channels: 2)
        var first = Clip(kind: .video, capturedAt: .now, duration: 1.5, preset: .jejuSea, videoURL: source)
        var silent = Clip(kind: .live, capturedAt: .now, duration: 1.5, preset: .jejuSea, videoURL: video)
        var last = Clip(kind: .video, capturedAt: .now, duration: 1.5, preset: .jejuSea, videoURL: source)
        first.setTrimRange(0.1...0.8)
        silent.setTrimRange(0.4...0.9)
        last.setTrimRange(0.5...1.2)
        // 합성 결과에서 소리가 남는 구간은 0.2~0.7초와 1.2~1.6초뿐이다.
        let levels: [(FilmAudioLevel, Double)] = [(.original, 1), (.half, 0.5), (.quarter, 0.25), (.muted, 0)]
        var original: [Double] = []
        for (level, expectedGain) in levels {
            let output = FilmVideoOutput(resolution: .hd, aspect: aspect, audio: level)
            let file = try await exportSound([first, silent, last], output: output, rotations: [silent.id: .r180])
            defer { try? FileManager.default.removeItem(at: file) }
            let movie = AVURLAsset(url: file)
            let duration = try await movie.load(.duration)
            #expect(abs(duration.seconds - 1.9) <= 1.0 / 30)
            let videoTracks = try await movie.loadTracks(withMediaType: .video)
            try #require(videoTracks.count == 1)
            let size = try await videoTracks[0].load(.naturalSize)
            #expect(size == FilmOutputResolution.hd.outputSize(for: aspect))

            // 소리를 끄더라도 무음인 가운데 클립과 그 회전이 그대로 남아야 한다.
            let generator = AVAssetImageGenerator(asset: movie)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for (time, rotated) in [(0.4, false), (0.9, true), (1.4, false)] {
                let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                let sampler = try PixelSampler(cgImage: frame, width: frame.width, height: frame.height)
                let pixel = sampler.rgb(x: frame.width / 3, y: frame.height / 3)
                #expect(pixel.r > 160 && pixel.b < 90)
                #expect(rotated ? pixel.g > 160 : pixel.g < 90)
            }

            let tracks = try await movie.loadTracks(withMediaType: .audio)
            if level == .muted {
                #expect(tracks.isEmpty)
                continue
            }
            try #require(tracks.count == 1)
            let rms = try audioRMS(movie, track: tracks[0], at: [0.04, 0.35, 0.85, 1.35, 1.72])
            #expect(rms[0] < 0.01 && rms[2] < 0.01 && rms[4] < 0.01)
            if level == .original {
                try #require(rms[1] > 0.2 && rms[3] > 0.2)
                original = rms
            }
            for index in [1, 3] {
                #expect(abs(rms[index] / original[index] - expectedGain) < 0.04)
            }
        }

        // 원본에 음성 트랙이 있어도 트림 구간과 겹치지 않으면 무음 트랙조차 만들지 않는다.
        last.setTrimRange(1...1.5)
        let file = try await exportSound([silent, last], output: .init(resolution: .hd, aspect: aspect, audio: .quarter))
        defer { try? FileManager.default.removeItem(at: file) }
        let tracks = try await AVURLAsset(url: file).loadTracks(withMediaType: .audio)
        #expect(tracks.isEmpty)
    }

    @Test func normalizedAudioTailDoesNotExtendOrShiftAdjacentSilentScenes() async throws {
        let video = try await makeQuadrantVideo(width: 320, height: 180, seconds: 1, fps: 30)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { for file in [video, source] { try? FileManager.default.removeItem(at: file) } }
        try await attachTone(to: video, destination: source, offset: 0.25, duration: 1, pulse: 0..<1)
        let input = AVURLAsset(url: source)
        let duration = try await input.load(.duration)
        let videos = try await input.loadTracks(withMediaType: .video)
        let track = try #require(videos.first)
        let range = try await track.load(.timeRange)
        try #require(range.start == .zero && abs(range.duration.seconds - 1) < 0.01 && duration.seconds > 1.1)

        // 가져오기 때 영상의 끝으로 정규화된 길이다. 원본이 짧아진 경우의 거부 조건은 유지한다.
        let main = Clip(kind: .video, capturedAt: .now, duration: range.end.seconds, preset: .jejuSea, videoURL: source)
        var first = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .jejuSea, videoURL: video)
        var last = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .jejuSea, videoURL: video)
        first.setTrimRange(0...0.5)
        last.setTrimRange(0.5...1)
        for level in [FilmAudioLevel.original, .muted] {
            let file = try await exportSound([first, main, last], output: .init(resolution: .hd, audio: level))
            defer { try? FileManager.default.removeItem(at: file) }
            let movie = AVURLAsset(url: file)
            let length = try await movie.load(.duration)
            #expect(abs(length.seconds - 2) <= 1.0 / 30)
            let audio = try await movie.loadTracks(withMediaType: .audio)
            if level == .muted {
                #expect(audio.isEmpty)
            } else {
                let sound = try #require(audio.first)
                let rms = try audioRMS(movie, track: sound, at: [0.2, 0.55, 0.88, 1.3, 1.58])
                #expect(rms[0] < 0.01 && rms[1] < 0.01 && rms[4] < 0.01)
                #expect(rms[2] > 0.2 && rms[3] > 0.2)
            }
        }
    }

    private func exportSound(_ clips: [Clip], output: FilmVideoOutput,
                             rotations: [Clip.ID: ClipRotation] = [:]) async throws -> URL {
        let stream = AVFoundationCompositionService().export(
            clips: clips, rotations: rotations, transforms: [:], clipLabels: [:], output: output
        )
        var file: URL?
        for await event in stream {
            switch event {
            case .completed(let url): file = url
            case .failed(let message): Issue.record("소리 설정을 적용하지 못했습니다. \(message)")
            case .progress: break
            }
        }
        return try #require(file)
    }

    private func attachTone(to video: URL, destination: URL, offset: Double, duration: Double,
                            pulse: Range<Double>, channels: Int = 1) async throws {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        do {
            let file = try AVAudioFile(forWriting: audio, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            try #require(Int(buffer.format.channelCount) == channels && !buffer.format.isInterleaved)
            let data = try #require(buffer.floatChannelData)
            for i in 0..<44_100 {
                let t = Double(i) / 44_100
                let value = pulse.contains(t) ? Float(0.5 * sin(2 * .pi * 440 * t)) : 0
                for channel in 0..<channels { data[channel][i] = value }
            }
            try file.write(from: buffer)
        }
        let fixture = AVMutableComposition()
        for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: type)
            let track = try #require(tracks.first)
            let target = try #require(fixture.addMutableTrack(withMediaType: type,
                                                              preferredTrackID: kCMPersistentTrackID_Invalid))
            if type == .video {
                let range = try await track.load(.timeRange)
                try target.insertTimeRange(range, of: track, at: .zero)
            } else {
                let length = CMTime(seconds: duration, preferredTimescale: 600)
                let start = CMTime(seconds: offset, preferredTimescale: 600)
                try target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: start)
            }
        }
        let muxer = try #require(AVAssetExportSession(asset: fixture, presetName: AVAssetExportPresetPassthrough))
        try await muxer.export(to: destination, as: .mov)
    }

    /// MP4의 실제 재생 시점에 맞춰 100ms씩 RMS를 계산한다. 비어 있는 편집 구간은 무음이다.
    private func audioRMS(_ movie: AVURLAsset, track: AVAssetTrack, at starts: [Double]) throws -> [Double] {
        let reader = try AVAssetReader(asset: movie)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        try #require(reader.startReading())
        var energy = [Double](repeating: 0, count: starts.count)
        var counts = [Int](repeating: 0, count: starts.count)
        while let sample = output.copyNextSampleBuffer() {
            guard let data = sample.dataBuffer, data.dataLength > 0 else { continue }
            let format = try #require(CMSampleBufferGetFormatDescription(sample))
            let stream = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee
            let rate = stream.mSampleRate
            let channels = Int(stream.mChannelsPerFrame)
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            try #require(rate > 0 && channels > 0 && pts.isFinite)
            let length = data.dataLength
            try #require(length.isMultiple(of: channels * MemoryLayout<Float>.stride))
            var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.stride)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            try #require(status == noErr)
            for (index, start) in starts.enumerated() {
                let lower = max(0, Int(((start - pts) * rate).rounded(.up)))
                let upper = min(samples.count / channels, Int(((start + 0.1 - pts) * rate).rounded(.up)))
                guard lower < upper else { continue }
                for value in samples[(lower * channels)..<(upper * channels)] {
                    energy[index] += Double(value) * Double(value)
                }
                counts[index] += (upper - lower) * channels
            }
        }
        if let error = reader.error { throw error }
        try #require(reader.status == .completed)
        return zip(energy, counts).map { $1 == 0 ? 0 : sqrt($0 / Double($1)) }
    }

    @Test(.serialized, arguments: FilmOutputResolution.allCases, FilmOutputAspect.allCases)
    func testExportedMP4UsesSelectedPortraitResolutionAt30FPS(
        resolution: FilmOutputResolution, aspect: FilmOutputAspect
    ) async throws {
        let expectedSize = switch (resolution, aspect) {
        case (.fourK, .story): CGSize(width: 2160, height: 3840)
        case (.fullHD, .story): CGSize(width: 1080, height: 1920)
        case (.hd, .story): CGSize(width: 720, height: 1280)
        case (.fourK, .feed): CGSize(width: 2160, height: 2700)
        case (.fullHD, .feed): CGSize(width: 1080, height: 1350)
        case (.hd, .feed): CGSize(width: 720, height: 900)
        }
        let srcURL = try await makeQuadrantVideo(width: 640, height: 360, seconds: 0.5, fps: 24,
                                                 markEdgesFrom: aspect == .feed ? 0 : nil)
        defer { try? FileManager.default.removeItem(at: srcURL) }
        let clip = Clip(kind: .video, capturedAt: Date(), duration: 0.5, preset: .jejuSea, videoURL: srcURL)
        let service = AVFoundationCompositionService()
        defer { withExtendedLifetime(service) {} }

        var outURL: URL?
        for await event in service.export(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:],
                                          resolution: resolution, aspect: aspect) {
            switch event {
            case .completed(let url): outURL = url
            case .failed(let message):
                Issue.record("\(resolution.title) export failed: \(message)")
                return
            case .progress: break
            }
        }

        let exportedURL = try #require(outURL)
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        #expect(exportedURL.pathExtension == "mp4")
        let asset = AVURLAsset(url: exportedURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try #require(videoTracks.first)
        let size = try await videoTrack.load(.naturalSize)
        let frameRate = try await videoTrack.load(.nominalFrameRate)
        #expect(size == expectedSize)
        #expect(abs(frameRate - 30) < 0.01)
        guard aspect == .feed else { return }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: .zero).image
        let w = first.width, h = first.height
        let sampler = try PixelSampler(cgImage: first, width: w, height: h)
        // 위아래 1/12에만 있는 띠가 원래 9:16 화면의 끝까지 살아 있어야 한다.
        let top = sampler.rgb(x: w / 4, y: h / 24)
        let bottom = sampler.rgb(x: w / 4, y: h - h / 24)
        #expect(top.r > 170 && top.b > 170 && top.g < 80)
        #expect(bottom.g > 170 && bottom.b > 170 && bottom.r < 80)
        // 여백은 확대된 장면이므로 띠가 안 보이며, 모서리까지 좌상 빨강·우상 초록이다.
        let left = sampler.rgb(x: 3, y: 3)
        let right = sampler.rgb(x: w - 4, y: 3)
        #expect(left.r > 170 && left.g < 80 && left.b < 80)
        #expect(right.g > 170 && right.r < 80 && right.b < 80)

        // 중앙선 바로 위에서 빨강과 파랑은 양옆 블러에서만 섞인다.
        let y = h / 2 - h / 80
        let side = sampler.rgb(x: w / 16, y: y)
        let sharp = sampler.rgb(x: w / 4, y: y)
        #expect(sharp.r > 170 && sharp.b < 50)
        #expect(side.r > 100 && side.b > sharp.b + 35)
    }

    /// 4분면(좌상 RED·우상 GREEN·좌하 BLUE·우하 YELLOW) 가로 영상을 만들어 export 한 뒤,
    /// 1080×1920 캔버스에서 전경 클립이 뒤집힘 없이 aspectFill 센터 크롭으로
    /// 캔버스 전체(상하 여백 없음)를 채우는지 확인한다.
    @Test func testCompositor_PlacesForegroundUnflipped_CenterCropFillsCanvas() async throws {
        let srcURL = try await makeQuadrantVideo(width: 640, height: 360, seconds: 0.5, fps: 24)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let clip = Clip(
            kind: .video,
            capturedAt: Date(),
            duration: 0.5,
            preset: .jejuSea,
            thumbnailData: nil,
            videoURL: srcURL,
            displaySize: CGSize(width: 640, height: 360)
        )

        let service = AVFoundationCompositionService()
        var outURL: URL?
        for await event in service.export(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:]) {
            switch event {
            case .completed(let url):
                outURL = url
            case .failed(let msg):
                Issue.record("export failed: \(msg)")
                return
            case .progress:
                break
            }
        }

        guard let exportedURL = outURL else {
            Issue.record("export never completed")
            return
        }
        defer { try? FileManager.default.removeItem(at: exportedURL) }

        // 약 0.25s 프레임을 정확히 추출.
        let asset = AVURLAsset(url: exportedURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = false
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let cgImage = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600)).image
        #expect(cgImage.width == 1080)
        #expect(cgImage.height == 1920)

        // 1080×1920 RGBA8 비트맵으로 그려 픽셀 샘플.
        let sampler = try PixelSampler(cgImage: cgImage, width: 1080, height: 1920)

        // 640×360(16:9) → 1080×1920: fillScale = max(1080/640, 1920/360) = 5.3333,
        // scaled 3413.33×1920, 좌우 센터 크롭. 소스 세로 중앙선(x=320)이 출력 x=540 에 매핑.
        // 4분면(전경, 선명): 좌상 RED · 우상 GREEN · 좌하 BLUE · 우하 YELLOW (경계 x=540, y=960).
        let topLeft = sampler.rgb(x: 270, y: 480)
        let topRight = sampler.rgb(x: 810, y: 480)
        let bottomLeft = sampler.rgb(x: 270, y: 1440)
        let bottomRight = sampler.rgb(x: 810, y: 1440)
        // 구(舊) 레터박스 영역이던 최상/최하단도 이제 선명한 전경이어야 한다(블러/검정 바 없음).
        // bottomEdge 는 우측 하단 자동 라벨 근처라, 라벨을 피하는지 손계산이 아니라
        // `LabelText.stampRect` 로 확인한다 (라벨 기하가 바뀌면 여기서 먼저 실패).
        let samplePoints: [(x: Int, y: Int)] = [
            (270, 480), (810, 480), (270, 1440), (810, 1440), (270, 40), (810, 1880),
        ]
        expectClearOfAutoLabelStamp(samplePoints, capturedAt: clip.capturedAt)

        let topEdge = sampler.rgb(x: 270, y: 40)
        let bottomEdge = sampler.rgb(x: 810, y: 1880)

        print("[CompositorRenderTests] topLeft=\(topLeft) topRight=\(topRight) bottomLeft=\(bottomLeft) bottomRight=\(bottomRight) topEdge=\(topEdge) bottomEdge=\(bottomEdge)")

        // 전경 4분면: 지배 채널 관계 검사 (±tolerance).
        #expect(topLeft.r > 150 && topLeft.g < 120 && topLeft.b < 120, "좌상단은 RED여야 함: \(topLeft)")
        #expect(topRight.g > 150 && topRight.r < 120 && topRight.b < 120, "우상단은 GREEN여야 함: \(topRight)")
        #expect(bottomLeft.b > 150 && bottomLeft.r < 120 && bottomLeft.g < 120, "좌하단은 BLUE여야 함: \(bottomLeft)")
        #expect(bottomRight.r > 150 && bottomRight.g > 150 && bottomRight.b < 120, "우하단은 YELLOW여야 함: \(bottomRight)")

        // 캔버스 최상/최하단까지 선명한 4분면 색 — 레터박스/블러 배경이 없어야 한다.
        #expect(topEdge.r > 150 && topEdge.g < 120 && topEdge.b < 120, "최상단도 RED 전경이어야 함: \(topEdge)")
        #expect(bottomEdge.r > 150 && bottomEdge.g > 150 && bottomEdge.b < 120, "최하단도 YELLOW 전경이어야 함: \(bottomEdge)")
    }

    /// 축소(scale 0.5): 전경이 캔버스를 못 덮고 상·하단에 여백이 생긴다. 그 여백은 **검정**이어야 한다
    /// (`ChalNaVideoCompositor` 의 불투명 검정 베이스). 이 사실은 지금까지 주석에만 있었다.
    ///
    /// 기하: 640×360 → fillScale = max(1080/640, 1920/360) = 5.3333, ×0.5 = 2.6667
    ///       → 전경 1706.67×960, 캔버스 중앙 배치 → y ∈ [480, 1440) 만 전경, 그 밖은 검정.
    ///       x 는 여전히 넘침(1706.67 > 1080)이라 좌우 여백은 없다.
    @Test func testCompositor_ScaleBelowFill_LeavesBlackMargin() async throws {
        let srcURL = try await makeQuadrantVideo(width: 640, height: 360, seconds: 0.5, fps: 24)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let clip = Clip(
            kind: .video,
            capturedAt: Date(),
            duration: 0.5,
            preset: .jejuSea,
            thumbnailData: nil,
            videoURL: srcURL,
            displaySize: CGSize(width: 640, height: 360)
        )

        let service = AVFoundationCompositionService()
        var outURL: URL?
        for await event in service.export(
            clips: [clip], rotations: [:],
            transforms: [clip.id: ClipTransform(scale: 0.5, offset: .zero)],
            clipLabels: [:]
        ) {
            switch event {
            case .completed(let url): outURL = url
            case .failed(let msg): Issue.record("export failed: \(msg)"); return
            case .progress: break
            }
        }
        guard let exportedURL = outURL else {
            Issue.record("export never completed")
            return
        }
        defer { try? FileManager.default.removeItem(at: exportedURL) }

        let asset = AVURLAsset(url: exportedURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = false
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let cgImage = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600)).image
        let sampler = try PixelSampler(cgImage: cgImage, width: 1080, height: 1920)

        // 여백 샘플 2곳(상단 밴드·하단 밴드 좌측) + 전경 샘플 1곳.
        // 자동 시각/날짜 라벨은 우측 하단이라 여백 밴드와 겹칠 수 있다 —
        // 손계산 주석이 아니라 `LabelText.stampRect` 로 회피를 확인한다.
        let samplePoints: [(x: Int, y: Int)] = [(100, 100), (100, 1800), (270, 700)]
        expectClearOfAutoLabelStamp(samplePoints, capturedAt: clip.capturedAt)

        let topMargin = sampler.rgb(x: 100, y: 100)
        let bottomMargin = sampler.rgb(x: 100, y: 1800)
        // x=270 → 소스 좌측 절반, y=700 → 전경 상단 절반 → 4분면 좌상 RED.
        let foreground = sampler.rgb(x: 270, y: 700)

        print("[CompositorRenderTests] topMargin=\(topMargin) bottomMargin=\(bottomMargin) foreground=\(foreground)")

        #expect(topMargin.r < 24 && topMargin.g < 24 && topMargin.b < 24,
                "축소 시 상단 여백은 검정이어야 함: \(topMargin)")
        #expect(bottomMargin.r < 24 && bottomMargin.g < 24 && bottomMargin.b < 24,
                "축소 시 하단 여백은 검정이어야 함: \(bottomMargin)")
        #expect(foreground.r > 150 && foreground.g < 120 && foreground.b < 120,
                "축소된 전경 상단 좌측은 RED 여야 함: \(foreground)")
    }

    // MARK: - Helpers

    /// 4분면 색상으로 채워진 클린 H.264 가로 영상을 만들어 temp URL 반환.
    /// 좌상 RED·우상 GREEN·좌하 BLUE·우하 YELLOW (상하/좌우 뒤집힘을 픽셀로 검출 가능하게).
    private func makeQuadrantVideo(width: Int, height: Int, seconds: Double, fps: Int,
                                   markEdgesFrom: Double? = nil, grayDiagonal: Bool = false) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("compositor-test-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: adaptorAttrs)
        writer.add(input)

        guard writer.startWriting() else {
            throw NSError(domain: "CompositorRenderTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "startWriting failed: \(String(describing: writer.error))"])
        }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(1, Int(seconds * Double(fps)))
        for frameIndex in 0..<frameCount {
            // input 이 준비될 때까지 대기.
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
            let buffer = try makeQuadrantBuffer(pool: adaptor.pixelBufferPool, width: width, height: height,
                                                markEdges: pts.seconds >= (markEdgesFrom ?? .infinity),
                                                grayDiagonal: grayDiagonal)
            if !adaptor.append(buffer, withPresentationTime: pts) {
                throw NSError(domain: "CompositorRenderTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "append failed: \(String(describing: writer.error))"])
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw NSError(domain: "CompositorRenderTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "finishWriting failed: \(String(describing: writer.error))"])
        }
        return url
    }

    /// 4분면 BGRA 픽셀 버퍼 생성. 좌표는 top-down (row 0 = 영상 위쪽).
    /// 좌상 RED·우상 GREEN·좌하 BLUE·우하 YELLOW.
    private func makeQuadrantBuffer(pool: CVPixelBufferPool?, width: Int, height: Int,
                                    markEdges: Bool, grayDiagonal: Bool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        if buffer == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
        }
        guard let pb = buffer else {
            throw NSError(domain: "CompositorRenderTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "pixel buffer create failed"])
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else {
            throw NSError(domain: "CompositorRenderTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "base address nil"])
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let halfW = width / 2
        let halfH = height / 2
        // BGRA: byte0=B, byte1=G, byte2=R, byte3=A.
        for y in 0..<height {
            for x in 0..<width {
                let top = y < halfH
                let left = x < halfW
                let (r, g, b): (UInt8, UInt8, UInt8)
                if markEdges && y < height / 12 {
                    (r, g, b) = (255, 0, 255)
                } else if markEdges && y >= height - height / 12 {
                    (r, g, b) = (0, 255, 255)
                } else if grayDiagonal && top == left {
                    (r, g, b) = (128, 128, 128)
                } else if top && left {        // RED
                    (r, g, b) = (255, 0, 0)
                } else if top && !left { // GREEN
                    (r, g, b) = (0, 255, 0)
                } else if !top && left { // BLUE
                    (r, g, b) = (0, 0, 255)
                } else {                 // YELLOW
                    (r, g, b) = (255, 255, 0)
                }
                let offset = y * bytesPerRow + x * 4
                ptr[offset + 0] = b
                ptr[offset + 1] = g
                ptr[offset + 2] = r
                ptr[offset + 3] = 255
            }
        }
        return pb
    }

    /// CGImage 를 고정 크기 RGBA8 비트맵에 그려 픽셀(top-down)을 샘플.
    private struct PixelSampler {
        let pixels: [UInt8]
        let width: Int
        let height: Int

        init(cgImage: CGImage, width: Int, height: Int) throws {
            self.width = width
            self.height = height
            let bytesPerRow = width * 4
            var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = buffer.withUnsafeMutableBytes({ raw -> CGContext? in
                CGContext(
                    data: raw.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            }) else {
                throw NSError(domain: "CompositorRenderTests", code: 6, userInfo: [NSLocalizedDescriptionKey: "CGContext create failed"])
            }
            // `ctx.draw` 후 메모리 row 0 = 시각상 위쪽(top)이 된다. 따라서 top-down 좌표를
            // 그대로(`cy = y`) 읽으면 화면 위쪽이 올바르게 샘플된다.
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.pixels = buffer
        }

        /// top-down 좌표(y=0 이 화면 위쪽)로 RGB 샘플. `ctx.draw` 후 메모리 row 0 = 시각상 위쪽이므로 `cy = y`.
        func rgb(x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
            let cx = min(max(x, 0), width - 1)
            let cy = min(max(y, 0), height - 1)
            let offset = cy * width * 4 + cx * 4
            return (Int(pixels[offset + 0]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
        }
    }
}

private extension AVAssetImageGenerator {
    /// async image(at:) 결과를 (CGImage, CMTime) 으로 받는 래퍼.
    func image(at time: CMTime) async throws -> (image: CGImage, actualTime: CMTime) {
        try await withCheckedThrowingContinuation { continuation in
            generateCGImageAsynchronously(for: time) { image, actualTime, error in
                if let image {
                    continuation.resume(returning: (image, actualTime))
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "CompositorRenderTests", code: 7))
                }
            }
        }
    }
}
