import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os
@testable import PhotosService

@Suite(.serialized)
struct StillPhotoMovieTests {
    @Test(arguments: Array(1...8))
    func imageBecomesAnUprightThreeSecondSilentMovie(orientation: Int) async throws {
        let source = try fixture(orientation: orientation)
        defer { try? FileManager.default.removeItem(at: source) }
        let progress = OSAllocatedUnfairLock(initialState: [Double]())
        let item = try #require(await loader(source).load { value in progress.withLock { $0.append(value) } })
        defer { withExtendedLifetime(item) {} }
        let url = try #require(item.videoURL)
        let size = orientation < 5 ? CGSize(width: 320, height: 180) : CGSize(width: 180, height: 320)
        #expect(item.kind == .image && item.duration == 3 && item.displaySize == size)
        #expect(item.capturedAt == ISO8601DateFormatter().date(from: "2026-12-12T18:00:00Z"))
        #expect(item.lease != nil)
        #expect(url.pathExtension == "mov")
        let contents = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(contents == [url.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: source.path))
        let values = progress.withLock { $0 }
        #expect(values.last == 1 && values == values.sorted())
        #expect(values.contains { $0 > 0.6 && $0 < 1 })

        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        try #require(videos.count == 1 && audio.isEmpty)
        let format = try await videos[0].load(.formatDescriptions)
        let description = try #require(format.first)
        #expect(CMFormatDescriptionGetMediaSubType(description) == kCMVideoCodecType_H264)
        let duration = try await asset.load(.duration)
        let naturalSize = try await videos[0].load(.naturalSize)
        let transform = try await videos[0].load(.preferredTransform)
        #expect(abs(duration.seconds - 3) < 0.001)
        #expect(naturalSize == size && transform.isIdentity)
        let properties = try await asset.load(.commonMetadata)
        #expect(!properties.contains { $0.identifier == .commonIdentifierLocation })
        // 왼쪽 위부터 행 순서로 읽은 네 모서리. 빨강, 초록, 파랑, 노랑으로 회전·반전을 구분한다.
        let expected = try #require([1: "RGBY", 2: "GRYB", 3: "YBGR", 4: "BYRG",
                                    5: "RBGY", 6: "BRYG", 7: "YGBR", 8: "GYRB"][orientation])
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for index in [0, 45, 89] {
            let frame = try await generator.image(at: CMTime(value: CMTimeValue(index), timescale: 30)).image
            #expect(try corners(frame) == expected)
        }
        let data = try #require(item.thumbnailData)
        let thumb = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let metadata = try #require(CGImageSourceCopyPropertiesAtIndex(thumb, 0, nil) as? [CFString: Any])
        #expect(metadata[kCGImagePropertyGPSDictionary] == nil)
        let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        let preview = try #require(CGImageSourceCreateImageAtIndex(thumb, 0, nil))
        #expect(try corners(preview) == expected)
    }

    @Test func transparentPhotoUsesWhiteBackgroundAndHasNoInventedDate() async throws {
        let source = try fixture(transparent: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let item = try #require(await loader(source).load())
        defer { withExtendedLifetime(item) {} }
        #expect(item.capturedAt == nil)
        let file = try #require(item.videoURL)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        let image = try await generator.image(at: .zero).image
        #expect(try corners(image) == "RGBW")
        let thumb = try #require(item.thumbnailData)
        let sourceImage = try #require(CGImageSourceCreateWithData(thumb as CFData, nil))
        let preview = try #require(CGImageSourceCreateImageAtIndex(sourceImage, 0, nil))
        #expect(try corners(preview) == "RGBW")
    }

    @Test func corruptedPictureCannotProduceAnEmptyOrPartialMovie() async throws {
        let source = try fixture()
        defer { try? FileManager.default.removeItem(at: source) }
        let broken = try Data(contentsOf: source).prefix(32)
        try broken.write(to: source)
        #expect(await loader(source).load() == nil)
        #expect(try Data(contentsOf: source) == broken)
    }

    @Test func interruptedWriterDeletesThePartialMovieAndCanRetry() async throws {
        let source = try fixture()
        let destination = temporary("mov")
        defer { for url in [source, destination] { try? FileManager.default.removeItem(at: url) } }
        let operation = Task {
            try await StillPhotoMovie.shared.make(from: source, to: destination) { fraction in
                if fraction > 0.15 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(FileManager.default.fileExists(atPath: source.path))
        let scene = try await StillPhotoMovie.shared.make(from: source, to: destination) { _ in }
        #expect(scene.size == CGSize(width: 320, height: 180))
        #expect(FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func threeSimultaneousImportsUseOnlyOneEncoderAtATime() async throws {
        let source = try fixture()
        let files = (0..<3).map { _ in temporary("mov") }
        defer { for url in [source] + files { try? FileManager.default.removeItem(at: url) } }
        let active = OSAllocatedUnfairLock(initialState: (count: 0, peak: 0))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for file in files {
                group.addTask {
                    _ = try await StillPhotoMovie.shared.make(from: source, to: file) { progress in
                        active.withLock { state in
                            if progress == 0.1 { state.count += 1 }
                            if progress == 1 { state.count -= 1 }
                            state.peak = max(state.peak, state.count)
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
        let result = active.withLock { $0 }
        #expect(result.count == 0 && result.peak == 1)
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test(arguments: [false, true])
    func cancellationAndTimeoutIgnoreLateProviderFiles(timeout: Bool) async throws {
        let source = try fixture()
        defer { try? FileManager.default.removeItem(at: source) }
        typealias Reply = @Sendable (URL?, Bool, (any Error)?) -> Void
        let callback = OSAllocatedUnfairLock<Reply?>(initialState: nil)
        let provider = NSItemProvider()
        provider.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier,
                                            fileOptions: [], visibility: .all) { complete in
            callback.withLock { $0 = complete }
            return Progress(totalUnitCount: 100)
        }
        let loader = PickedMediaLoader(assetID: nil, provider: provider,
                                       idleTimeout: timeout ? .milliseconds(200) : .seconds(5))
        let work = Task { await loader.load() }
        let deadline = ContinuousClock.now + .seconds(3)
        while callback.withLock({ $0 == nil }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let finish = try #require(callback.withLock { $0 })
        if !timeout { work.cancel() }
        #expect(await work.value == nil)
        finish(source, false, nil)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    private func loader(_ url: URL) -> PickedMediaLoader {
        let provider = NSItemProvider()
        let type = url.pathExtension == "png" ? UTType.png : UTType.jpeg
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) {
            complete in complete(url, false, nil)
            return nil
        }
        return PickedMediaLoader(assetID: nil, provider: provider)
    }

    private func temporary(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    private func fixture(orientation: Int = 1, transparent: Bool = false) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 321, height: 181, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 321, height: 181))
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]
        for (index, rgb) in colors.enumerated() {
            if transparent && index == 3 { continue }
            context.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            context.fill(CGRect(x: index % 2 * 160, y: (1 - index / 2) * 90, width: 161, height: 91))
        }
        let image = try #require(context.makeImage())
        let url = temporary(transparent ? "png" : "jpg")
        let type: UTType = transparent ? .png : .jpeg
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:13 03:00:00",
                kCGImagePropertyExifOffsetTimeOriginal: "+09:00"
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.5, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 127.1, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any]
        ]
        CGImageDestinationAddImage(destination, image, transparent ? nil : properties as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private func corners(_ image: CGImage) throws -> String {
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        var result = ""
        for y in [image.height / 4, image.height * 3 / 4] {
            for x in [image.width / 4, image.width * 3 / 4] {
                let pixel = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
                let color = withExtendedLifetime(context) { (bytes[0] > 145, bytes[1] > 145, bytes[2] > 145) }
                switch color {
                case (true, false, false): result.append("R")
                case (false, true, false): result.append("G")
                case (false, false, true): result.append("B")
                case (true, true, false): result.append("Y")
                case (true, true, true): result.append("W")
                default: result.append("?")
                }
            }
        }
        return result
    }
}
