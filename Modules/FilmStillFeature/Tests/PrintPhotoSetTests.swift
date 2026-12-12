import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

struct PrintPhotoSetTests {
    @Test(arguments: Array(1...8))
    func correctsEveryExifOrientationBeforeProviderFileDisappears(orientation: Int) throws {
        let url = try fixture(orientation: orientation)
        defer { try? FileManager.default.removeItem(at: url) }
        let input = try PrintPhotoInput(contentsOf: url)
        try FileManager.default.removeItem(at: url)

        // A 빨강, B 초록, C 파랑, D 노랑. 왼쪽 위부터 행 순서로 읽는다.
        let expected = ["ABCD", "BADC", "DCBA", "CDAB", "ACBD", "CADB", "DBCA", "BDAC"][orientation - 1]
        let thumbnail = try preview(input.thumbnail)
        for picture in [input.image, thumbnail] {
            #expect(try corners(picture) == expected)
            #expect((picture.height > picture.width) == (orientation >= 5))
        }
        #expect(max(input.image.width, input.image.height) == 480)
        #expect(max(thumbnail.width, thumbnail.height) == 240)
    }

    @Test func boundsLargeImagesAndRemovesLocationCaptureDateAndArtist() throws {
        let url = try fixture(width: 3072, height: 1536, orientation: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let before = try properties(original)
        try #require(before[kCGImagePropertyGPSDictionary] != nil)
        try #require(field(before, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal) != nil)
        try #require(field(before, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist) != nil)

        let input = try PrintPhotoInput(contentsOf: url)
        #expect(input.image.width == 960 && input.image.height == 1920)
        #expect(input.image.bitsPerComponent == 8)
        #expect(input.image.colorSpace?.name as String? == CGColorSpace.sRGB as String)
        #expect(try corners(input.image) == "CADB")
        let thumbnail = try #require(CGImageSourceCreateWithData(input.thumbnail as CFData, nil))
        let after = try properties(thumbnail)
        #expect(after[kCGImagePropertyGPSDictionary] == nil)
        #expect(field(after, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal) == nil)
        #expect(field(after, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist) == nil)
        #expect((after[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        #expect((after[kCGImagePropertyPixelWidth] as? Int) == 120)
        #expect((after[kCGImagePropertyPixelHeight] as? Int) == 240)
    }

    @Test func onlyOneLandscapePhotoCanUseTheFullThreePageWidth() throws {
        // 파일에 저장된 가로·세로와 화면에 보이는 방향이 다를 수 있다.
        for (width, height, orientation, expected) in [(3840, 1920, 1, "ABCD"), (1920, 3840, 7, "DBCA")] {
            try autoreleasepool {
                let url = try fixture(width: width, height: height, orientation: orientation)
                defer { try? FileManager.default.removeItem(at: url) }
                let single = try PrintPhotoInput(contentsOf: url, single: true)
                let batch = try PrintPhotoInput(contentsOf: url)
                #expect(single.image.width == 3240 && single.image.height == 1620)
                #expect(try corners(single.image) == expected)
                let thumbnail = try preview(single.thumbnail)
                #expect(thumbnail.width == 240 && thumbnail.height == 120)
                #expect(try corners(thumbnail) == expected)
                #expect(batch.image.width == 1920 && batch.image.height == 960)
                _ = try PrintPhotoSet(images: [single.image], thumbnails: [single.thumbnail])
                #expect(throws: CocoaError.self) {
                    try PrintPhotoSet(images: [single.image, batch.image], thumbnails: [single.thumbnail, batch.thumbnail])
                }
            }
        }
    }

    @Test func portraitAndSquareStayBoundedAndSmallImagesAreNotUpscaled() throws {
        for (width, height, orientation, expectedWidth, expectedHeight) in [
            (3072, 1536, 6, 960, 1920), (2048, 2048, 1, 1920, 1920),
            (900, 1800, 1, 900, 1800), (400, 200, 1, 400, 200),
        ] {
            try autoreleasepool {
                let url = try fixture(width: width, height: height, orientation: orientation)
                defer { try? FileManager.default.removeItem(at: url) }
                let photo = try PrintPhotoInput(contentsOf: url, single: true)
                #expect(photo.image.width == expectedWidth)
                #expect(photo.image.height == expectedHeight)
            }
        }
    }

    @Test(arguments: [1, 2, 3])
    func selectionOrderAspectProgressAndIdentity(count: Int) async throws {
        let urls = try [
            fixture(width: 180, height: 360),
            fixture(width: 120, height: 120),
            fixture(width: 400, height: 200),
        ]
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        let events = LoadEvents()
        let set = try await PrintPhotoSet.load(count: count) { index in
            await events.start(index)
            return try PrintPhotoInput(contentsOf: urls[index])
        } progress: { number, preview in
            await events.record(number, preview)
        }
        let log = await events.log
        let previews = await events.previews
        let expected = (0..<count).flatMap { index -> [LoadEvents.Event] in
            [.start(index), .loaded(index + 1)]
        }
        #expect(log == expected)
        #expect(set.aspects == Array([CGFloat(0.5), 1, 2].prefix(count)))
        #expect(set.images.count == count && set.thumbnails.count == count)
        #expect(previews == Array(repeating: set.thumbnails.first, count: count))
        #expect(set.images[0].width == 180 && set.images[0].height == 360)
        let copy = set
        let another = try PrintPhotoSet(images: set.images, thumbnails: set.thumbnails)
        #expect(copy == set)
        #expect(another != set)
    }

    @Test func transparentPNGHasMatchingWhitePaperInBothSizes() throws {
        let url = temporaryJPEG().deletingPathExtension().appendingPathExtension("png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(
            data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 300, height: 300))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 150, height: 300))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        let input = try PrintPhotoInput(contentsOf: url)
        #expect(try corners(input.image) == "AWAW")
        #expect(try corners(preview(input.thumbnail)) == "AWAW")
    }

    @Test func rejectsInvalidCountsAndIncompleteSelection() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let input = try PrintPhotoInput(contentsOf: url)
        for count in [0, 4] {
            #expect(throws: CocoaError.self) {
                try PrintPhotoSet(
                    images: Array(repeating: input.image, count: count),
                    thumbnails: Array(repeating: input.thumbnail, count: count)
                )
            }
            await #expect(throws: CocoaError.self) {
                try await PrintPhotoSet.load(count: count, photoAt: { _ in
                    Issue.record("잘못된 개수로 사진을 요청했습니다")
                    return input
                }, progress: { _, _ in })
            }
        }
        #expect(throws: CocoaError.self) { try PrintPhotoSet(images: [input.image], thumbnails: []) }
        #expect(throws: CocoaError.self) { try PrintPhotoSet(images: [input.image], thumbnails: [Data()]) }
        await #expect(throws: CocoaError.self) {
            try await PrintPhotoInput.receive { reply in
                reply(.success(nil))
                return Progress(totalUnitCount: 1)
            }
        }
    }

    @Test func damagedMiddlePhotoStopsBeforeThirdPhoto() async throws {
        let url = try fixture()
        let bad = temporaryJPEG()
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: bad)
        }
        #expect(throws: CocoaError.self) { try PrintPhotoInput(contentsOf: bad) }
        try Data().write(to: bad)
        #expect(throws: CocoaError.self) { try PrintPhotoInput(contentsOf: bad) }
        try Data(contentsOf: url).prefix(24).write(to: bad)
        let events = LoadEvents()
        await #expect(throws: CocoaError.self) {
            try await PrintPhotoSet.load(count: 3, photoAt: { index in
                await events.start(index)
                return try PrintPhotoInput(contentsOf: index == 1 ? bad : url)
            }, progress: { number, preview in
                await events.record(number, preview)
            })
        }
        let log = await events.log
        #expect(log == [.start(0), .loaded(1), .start(1)])
    }

    @Test func cancellationAtProgressStopsTheNextRequestAndTheFinalResult() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        for count in [1, 3] {
            let events = LoadEvents()
            let work = Task {
                try await PrintPhotoSet.load(count: count, photoAt: { index in
                    await events.start(index)
                    return try PrintPhotoInput(contentsOf: url)
                }, progress: { number, preview in
                    await events.record(number, preview)
                    withUnsafeCurrentTask { $0?.cancel() }
                })
            }
            await #expect(throws: CancellationError.self) { try await work.value }
            let log = await events.log
            #expect(log == [.start(0), .loaded(1)])
        }
    }

    @Test func receivedFileOnlyCompletesOnceAndLateResultsCannotRestartCancelledWork() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let photo = try PrintPhotoInput(contentsOf: url)
        let result = try await PrintPhotoInput.receive { complete in
            complete(.success(photo))
            complete(.failure(CocoaError(.fileReadCorruptFile)))
            return Progress(totalUnitCount: 1)
        }
        #expect(result.thumbnail == photo.thumbnail)

        typealias Reply = @Sendable (Result<PrintPhotoInput?, any Error>) -> Void
        let (callbacks, signal) = AsyncStream<Reply>.makeStream()
        let progress = Progress(totalUnitCount: 1)
        let work = Task {
            try await PrintPhotoInput.receive { complete in
                signal.yield(complete)
                signal.finish()
                return progress
            }
        }
        var iterator = callbacks.makeAsyncIterator()
        let reply = await iterator.next()
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(progress.isCancelled)
        reply?(.success(photo))
    }

    @Test func cancellationWhileStartingTransferCancelsProviderWithoutWaitingForCallback() async {
        let progress = Progress(totalUnitCount: 1)
        let work = Task {
            try await PrintPhotoInput.receive { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return progress
            }
        }
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(progress.isCancelled)
    }

    private actor LoadEvents {
        enum Event: Equatable, Sendable { case start(Int), loaded(Int) }
        var log: [Event] = []
        var previews: [Data?] = []
        func start(_ index: Int) { log.append(.start(index)) }
        func record(_ number: Int, _ preview: Data?) {
            log.append(.loaded(number))
            previews.append(preview)
        }
    }

    private func temporaryJPEG() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
    }

    private func fixture(width: Int = 480, height: Int = 320, orientation: Int = 1) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]
        for (index, rgb) in colors.enumerated() {
            context.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            context.fill(CGRect(x: index % 2 * width / 2, y: (1 - index / 2) * height / 2,
                                width: width / 2, height: height / 2))
        }
        let image = try #require(context.makeImage())
        let url = temporaryJPEG()
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        let metadata: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:13 03:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Private Artist"],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.5, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 127.1, kCGImagePropertyGPSLongitudeRef: "E",
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private func properties(_ source: CGImageSource) throws -> [CFString: Any] {
        try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func field(_ values: [CFString: Any], _ group: CFString, _ key: CFString) -> Any? {
        (values[group] as? [CFString: Any])?[key]
    }

    private func preview(_ bytes: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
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
                let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
                let color = withExtendedLifetime(context) { (data[0] > 145, data[1] > 145, data[2] > 145) }
                switch color {
                case (true, false, false): result.append("A")
                case (false, true, false): result.append("B")
                case (false, false, true): result.append("C")
                case (true, true, false): result.append("D")
                case (true, true, true): result.append("W")
                default: result.append("?")
                }
            }
        }
        return result
    }
}
