import AVFoundation
import CompositionService
import Foundation
import Models
import Photos
@testable import PhotosService
import Testing
import UniformTypeIdentifiers
import os

struct PickedMediaLoaderTests {
    @Test func editedMotionAndStillTakePriorityInEveryOrder() throws {
        let mixed: [PHAssetResourceType] = [.pairedVideo, .photo, .fullSizeVideo, .video, .fullSizePairedVideo, .fullSizePhoto]
        func check(_ types: [PHAssetResourceType]) throws {
            let live = MotionResourceSelection(types, kind: .livePhoto)
            let movie = MotionResourceSelection(types, kind: .video)
            let liveIndex = try #require(live.videoIndex)
            let stillIndex = try #require(live.stillIndex)
            let movieIndex = try #require(movie.videoIndex)
            #expect(types[liveIndex] == .fullSizePairedVideo)
            #expect(types[stillIndex] == .fullSizePhoto)
            #expect(types[movieIndex] == .fullSizeVideo)
            #expect(movie.stillIndex == nil)
            #expect(!live.canTryAnotherSource(after: nil))
            #expect(!movie.canTryAnotherSource(after: nil))
        }
        for start in mixed.indices {
            let rotated = Array(mixed[start...]) + Array(mixed[..<start])
            try check(rotated)
            try check(Array(rotated.reversed()))
        }
    }

    @Test func livePhotoDoesNotRevealAnOriginalStillIfOnlyTheMovieWasEdited() {
        let live = MotionResourceSelection([.photo, .pairedVideo, .fullSizePairedVideo], kind: .livePhoto)
        #expect(live.videoIndex == 2 && live.stillIndex == nil && live.hasEditedMovie)
        let still = MotionResourceSelection([.photo, .pairedVideo, .fullSizePhoto], kind: .livePhoto)
        #expect(still.stillIndex == 2 && still.videoIndex == nil)
        #expect(still.editedPhotoIndex(for: .image) == 2)
        #expect(still.editedPhotoIndex(for: .livePhoto) == nil)
        #expect(still.editedPhotoIndex(for: .unsupported) == nil)
        #expect(live.editedPhotoIndex(for: .image) == nil)
        #expect(!still.canTryAnotherSource(after: nil))
        let plain = MotionResourceSelection([.video, .pairedVideo, .photo], kind: .livePhoto)
        #expect(plain.videoIndex == 1 && plain.stillIndex == 2)
        #expect(plain.canTryAnotherSource(after: nil))
        let movie = MotionResourceSelection([.pairedVideo, .video, .photo], kind: .video)
        #expect(movie.videoIndex == 1 && movie.stillIndex == nil)
        #expect(movie.canTryAnotherSource(after: nil))
        #expect(MotionResourceSelection([.fullSizePairedVideo], kind: .video).videoIndex == nil)
        #expect(MotionResourceSelection([.fullSizeVideo], kind: .livePhoto).videoIndex == nil)
    }

    @Test func unreadableEditedMovieNeverRetriesThePlayableOriginal() async throws {
        let original = try await fixtureURL()
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        try Data("damaged".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        let candidates = [original, broken]
        for kind in [PhotoLibraryAssetKind.livePhoto, .video] {
            let types: [PHAssetResourceType] = kind == .livePhoto ? [.pairedVideo, .fullSizePairedVideo] : [.video, .fullSizeVideo]
            let choice = MotionResourceSelection(types, kind: kind)
            let index = try #require(choice.videoIndex)
            let provider = NSItemProvider()
            registerMovie(at: candidates[index], on: provider)
            let item = await PickedMediaLoader(assetID: nil, provider: provider).load()
            #expect(item == nil)
            #expect(!choice.canTryAnotherSource(after: item))
        }
    }

    @Test func delayedMovieUsesTheFirstVideoFrameAndExcludesBothAudioOnlyEnds() async throws {
        let source = try await fixtureURL()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try await movieWithAudioTail(source, in: folder, delayedVideo: true)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration)
        try #require(duration.seconds > 1.15)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let audio = try #require(tracks.first)
        let audioRange = try await audio.load(.timeRange)
        #expect(audioRange.start == .zero && audioRange.end.seconds > 1.15)

        let provider = NSItemProvider()
        registerMovie(at: url, on: provider)
        let item = try #require(await PickedMediaLoader(assetID: nil, provider: provider).load())
        defer { withExtendedLifetime(item) {} }
        let length = try #require(item.duration)
        let timing = try #require(await PhotoLibraryClient.liveValue.videoTiming(for: url))
        let oldDuration = try #require(await PhotoLibraryClient.liveValue.loadVideoDuration(url))
        #expect(abs(item.sourceStart - 0.02) < 0.001)
        #expect(abs(length - 1) < 0.001)
        #expect(abs(timing.sourceStart - item.sourceStart) < 0.000001)
        #expect(abs(timing.duration - length) < 0.000001 && oldDuration == timing.duration)
        #expect(item.thumbnailData?.isEmpty == false)
        let copied = try #require(item.videoURL)
        #expect(try Data(contentsOf: copied) == Data(contentsOf: url))

        var clip = Clip(kind: .video, capturedAt: .now, duration: length, preset: .jejuSea,
                        videoURL: copied, lease: item.lease, sourceStart: item.sourceStart)
        let service = AVFoundationCompositionService()
        for start in [0.0, 0.25] {
            clip.setTrimRange(start...length)
            let preview = await service.firstFrame(clip: clip, rotations: [:], transforms: [:],
                                                   clipLabels: [:], lyrics: nil, aspect: .story)
            #expect(preview?.isEmpty == false)
            #expect(abs(clip.fileTrimRange.lowerBound - start - 0.02) < 0.001)
        }
    }

    @Test func absentVideoMetadataFailsWithoutUsingTheAudioTrackOrAnEstimatedDuration() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            audio.frameLength = audio.frameCapacity
            audio.floatChannelData?[0].initialize(repeating: 0, count: Int(audio.frameLength))
            try AVAudioFile(forWriting: file, settings: format.settings).write(from: audio)
        }
        let asset = AVURLAsset(url: file)
        let length = try await asset.load(.duration)
        #expect(length.seconds > 0)
        #expect(await playableVideoRange(asset) == nil)
        #expect(await PhotoLibraryClient.liveValue.loadVideoDuration(file) == nil)
        let timing = await PhotoLibraryClient.liveValue.videoTiming(for: file)
        #expect(timing == nil)
    }

    @Test func onlyTheLegacyClientWithoutARangeEndpointUsesTheDurationFallback() async throws {
        var client = PhotoLibraryClient.testValue
        let fake = URL(fileURLWithPath: "/arbitrary.mov")
        client.loadVideoDuration = { _ in 1.5 }
        let legacy = try #require(await client.videoTiming(for: fake))
        #expect(legacy.sourceStart == 0 && legacy.duration == 1.5)
        client.loadVideoRange = { _ in nil }
        let unavailable = await client.videoTiming(for: fake)
        #expect(unavailable == nil)
    }

    @Test func pickerAndLibraryUseTheEndOfTheVideoInAMovieWithAnAudioTail() async throws {
        let source = try await fixtureURL()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try await movieWithAudioTail(source, in: folder)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let range = try await track.load(.timeRange)
        try #require(range.start == .zero && duration.seconds > range.end.seconds + 0.1)

        let provider = NSItemProvider()
        registerMovie(at: url, on: provider)
        let item = try #require(await PickedMediaLoader(assetID: nil, provider: provider).load())
        defer { withExtendedLifetime(item) {} }
        let picked = try #require(item.duration)
        let library = try #require(await PhotoLibraryClient.liveValue.loadVideoDuration(url))
        #expect(item.sourceStart == 0)
        #expect(abs(picked - range.end.seconds) < 0.001)
        #expect(abs(library - picked) < 0.001)
        #expect(item.thumbnailData != nil)
        let clip = Clip(kind: .video, capturedAt: .now, duration: picked, preset: .jejuSea,
                        videoURL: item.videoURL, lease: item.lease)
        let service = AVFoundationCompositionService()
        let poster = await service.firstFrame(clip: clip, rotations: [:], transforms: [:], clipLabels: [:],
                                              lyrics: nil, aspect: .feed)
        #expect(poster != nil)
        let stream = service.export(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:],
                                    output: FilmVideoOutput(resolution: .hd, aspect: .feed))
        var output: URL?
        for await event in stream {
            switch event {
            case let .completed(file): output = file
            case let .failed(message): Issue.record("내보내기 실패 \(message)")
            case .progress: break
            }
        }
        let file = try #require(output)
        defer { try? FileManager.default.removeItem(at: file) }
        let movie = AVURLAsset(url: file)
        let rendered = try await movie.load(.duration)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        #expect(abs(rendered.seconds - picked) <= 1.0 / 30)
        #expect(audio.count == 1)
    }

    /// 기본은 영상 0~1초와 음원 0.25~1.25초. 지연된 영상은 0.02~1.02초이고 음원은 0~1.25초다.
    private func movieWithAudioTail(_ source: URL, in folder: URL, delayedVideo: Bool = false) async throws -> URL {
        let audio = folder.appendingPathComponent("shifted.m4a")
        do {
            let file = try AVAudioFile(forWriting: audio, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000
            ])
            let frames: AVAudioFrameCount = delayedVideo ? 55_125 : 44_100
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
            buffer.frameLength = buffer.frameCapacity
            let samples = try #require(buffer.floatChannelData)
            for i in 0..<Int(frames) {
                let t = Double(i) / 44_100
                samples[0][i] = Float(0.5 * sin(2 * .pi * 440 * t))
            }
            try file.write(from: buffer)
        }
        let fixture = AVMutableComposition()
        for (file, type) in [(source, AVMediaType.video), (audio, AVMediaType.audio)] {
            let input = AVURLAsset(url: file)
            let tracks = try await input.loadTracks(withMediaType: type)
            let track = try #require(tracks.first)
            let target = try #require(fixture.addMutableTrack(withMediaType: type,
                                                              preferredTrackID: kCMPersistentTrackID_Invalid))
            let videoStart = delayedVideo ? CMTime(value: 1, timescale: 50) : CMTime.zero
            let audioStart = delayedVideo ? CMTime.zero : CMTime(value: 1, timescale: 4)
            let start = type == .video ? videoStart : audioStart
            let length = CMTime(value: type == .audio && delayedVideo ? 5 : 4, timescale: 4)
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: start)
        }
        let destination = folder.appendingPathComponent("tail.mp4")
        let muxer = try #require(AVAssetExportSession(asset: fixture, presetName: AVAssetExportPresetPassthrough))
        try await muxer.export(to: destination, as: .mp4)
        return destination
    }

    @Test func movieProviderCopiesAPlayableFileAndGeneratesAThumbnail() async throws {
        let source = try await fixtureURL()
        let provider = NSItemProvider()
        registerMovie(at: source, on: provider)
        let fractions = OSAllocatedUnfairLock(initialState: [Double]())
        let item = try #require(await PickedMediaLoader(assetID: nil, provider: provider).load { fraction in
            fractions.withLock { $0.append(fraction) }
        })
        let url = try #require(item.videoURL)
        defer { withExtendedLifetime(item) {} }
        #expect(item.lease != nil)
        #expect(url != source)
        #expect(try Data(contentsOf: url) == Data(contentsOf: source))
        #expect(item.kind == .video)
        #expect(item.thumbnailData != nil)
        #expect((item.duration ?? 0) > 0)
        #expect(fractions.withLock { $0.last } == 1)
    }

    @Test func stalledLivePhotoFallsBackToItsAdvertisedMovie() async throws {
        let source = try await fixtureURL()
        let provider = StalledLivePhotoProvider()
        registerMovie(at: source, on: provider)
        let loader = PickedMediaLoader(assetID: nil, provider: provider, idleTimeout: .seconds(1))
        let item = try #require(await loader.load())
        let url = try #require(item.videoURL)
        defer { withExtendedLifetime(item) {} }
        #expect(item.lease != nil)
        #expect(provider.liveRequest.isCancelled)
        provider.finishLiveRequest()
        #expect(item.kind == .livePhoto)
        #expect(item.thumbnailData != nil)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func cancellingAnUnresponsiveProviderSkipsTheMovieFallback() async throws {
        let provider = StalledLivePhotoProvider()
        let movieLoads = OSAllocatedUnfairLock(initialState: 0)
        provider.registerFileRepresentation(forTypeIdentifier: UTType.mpeg4Movie.identifier,
                                            fileOptions: [], visibility: .all) { complete in
            movieLoads.withLock { $0 += 1 }
            complete(nil, false, CocoaError(.fileReadNoSuchFile))
            return nil
        }
        let loader = PickedMediaLoader(assetID: nil, provider: provider)
        let task = Task { await loader.load() }
        try await waitUntil { provider.hasStarted }
        task.cancel()
        #expect(await task.value == nil)
        try await waitUntil { provider.liveRequest.isCancelled }
        provider.finishLiveRequest()
        #expect(movieLoads.withLock { $0 } == 0)
    }

    @Test func emptyStillImageDoesNotCreateAClip() async {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) { complete in
            complete(Data(), nil)
            return nil
        }
        #expect(await PickedMediaLoader(assetID: nil, provider: provider).load() == nil)
    }

    @Test func brokenLivePhotoAndMovieDoNotImportTheirStillPreviews() async {
        let live = StalledLivePhotoProvider()
        let movie = NSItemProvider()
        movie.registerFileRepresentation(forTypeIdentifier: UTType.mpeg4Movie.identifier,
                                         fileOptions: [], visibility: .all) { complete in
            complete(nil, false, CocoaError(.fileReadCorruptFile))
            return nil
        }
        let previews = OSAllocatedUnfairLock(initialState: 0)
        for provider in [live, movie] {
            provider.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier,
                                                fileOptions: [], visibility: .all) { complete in
                previews.withLock { $0 += 1 }
                complete(nil, false, CocoaError(.fileReadNoSuchFile))
                return nil
            }
            let loader = PickedMediaLoader(assetID: nil, provider: provider, idleTimeout: .milliseconds(100))
            #expect(await loader.load() == nil)
        }
        live.finishLiveRequest()
        #expect(previews.withLock { $0 } == 0)
    }

    @Test func lastOwnerReleasesOnlyTheImportedFolder() async throws {
        let source = try await fixtureURL()
        let provider = NSItemProvider()
        registerMovie(at: source, on: provider)
        var item = await PickedMediaLoader(assetID: nil, provider: provider).load()
        let url = try #require(item?.videoURL)
        var duplicate = item
        item = nil
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(duplicate?.lease != nil)
        duplicate = nil
        try await waitUntil { !FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    private func fixtureURL() async throws -> URL {
        let clips = try await BundledDevMediaSource().resolve(assetIDs: ["dev-jeju-sea"])
        return try #require(clips.first?.videoURL)
    }

    private func registerMovie(at url: URL, on provider: NSItemProvider) {
        provider.registerFileRepresentation(forTypeIdentifier: UTType.mpeg4Movie.identifier,
                                            fileOptions: [], visibility: .all) { complete in
            complete(url, false, nil)
            return nil
        }
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(predicate())
    }
}

private final class StalledLivePhotoProvider: NSItemProvider, @unchecked Sendable {
    typealias Reply = @Sendable ((any NSItemProviderReading)?, (any Error)?) -> Void

    let liveRequest = Progress(totalUnitCount: 100)
    private let reply = OSAllocatedUnfairLock<Reply?>(initialState: nil)
    var hasStarted: Bool { reply.withLock { $0 != nil } }

    override func canLoadObject(ofClass aClass: any NSItemProviderReading.Type) -> Bool {
        aClass == PHLivePhoto.self
    }

    override func loadObject(ofClass aClass: any NSItemProviderReading.Type,
                             completionHandler: @escaping Reply) -> Progress {
        reply.withLock { $0 = completionHandler }
        return liveRequest
    }

    func finishLiveRequest() {
        let completion = reply.withLock { value in
            defer { value = nil }
            return value
        }
        completion?(nil, CocoaError(.userCancelled))
    }
}
