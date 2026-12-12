import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

@Suite(.serialized)
struct PhotoPrintRendererTests {
    @Test(arguments: FilmStillFormat.allCases)
    func twoAndThreeRowsMatchTheVisibleCropAxis(_ format: FilmStillFormat) {
        for count in 2...3 {
            for paper in PrintPaper.allCases {
                let geometry = FilmStripGeometry(format: format, paper: paper, count: count)
                let cells = (0..<count).map(geometry.rect(for:))
                let first = cells[0]
                #expect(first.minY == (paper == .none ? 40 : 54))
                #expect(cells[count - 1].maxY == CGFloat(format.height - (paper == .none ? 40 : 182)))
                #expect(cells[1].minY - first.maxY == 14)
                #expect(cells.allSatisfy { $0.integral == $0 && $0.size == first.size })
                #expect(geometry.isHorizontal(aspect: 4))
                #expect(!geometry.isHorizontal(aspect: 0.25))
                #expect(!geometry.isHorizontal(aspect: 1))
                // 같은 가로 사진도 칸의 비율에 따라 잘리는 축이 다르다.
                #expect(geometry.isHorizontal(aspect: 1.5) == (1.5 > first.width / first.height))
                for aspect: CGFloat in [0.25, 4] {
                    let excess = aspect == 4 ? first.height * aspect - first.width : first.width / aspect - first.height
                    let distance = excess * 0.25
                    #expect(geometry.position(from: 0.5, translation: distance / 2, scale: 0.25, aspect: aspect) == 0)
                    #expect(geometry.position(from: 0.5, translation: -distance / 2, scale: 0.25, aspect: aspect) == 1)
                }
                for aspect: CGFloat in [0, .nan, .infinity, first.width / first.height] {
                    #expect(geometry.position(from: 0.4, translation: 100, scale: 0.3, aspect: aspect) == 0.4)
                }
            }
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func bothCropExtremesUseTheSelectedPhotoInEachRow(_ format: FilmStillFormat) async throws {
        for count in 2...3 {
            let renderer = FilmStillRenderer(photos: try photos(count))
            let cover = PrintCover(paper: count == 2 ? .white : .none)
            let geometry = FilmStripGeometry(format: format, paper: cover.paper, count: count)
            for position: Double in [0, 1] {
                let selection = strip(count == 2 ? [0, 1] : [0, 1, 2], position: position)
                let image = try decode(await renderer.stripJPEG(selection, format: format, cover: cover))
                #expect(image.width == 1080 && image.height == format.height)
                let wide = try pixel(image, x: 540, y: Int(geometry.rect(for: 0).midY))
                let tall = try pixel(image, x: 540, y: Int(geometry.rect(for: 1).midY))
                #expect(position == 0 ? wide.isRed : wide.isBlue)
                #expect(position == 0 ? tall.isGreen : tall.isYellow)
                if count == 3 {
                    let square = try pixel(image, x: 540, y: Int(geometry.rect(for: 2).midY))
                    #expect(square.isMagenta)
                }
                let gap = try pixel(image, x: 540, y: Int(geometry.rect(for: 0).maxY) + 7)
                #expect(count == 2 ? gap.r > 225 : gap.r < 65)
            }
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func fullFrameFitsBothOrientationsWithGradedBlurAndNoCopiedMetadata(_ format: FilmStillFormat) async throws {
        let wide = try fixture(0)
        let tagged = try jpeg(wide, tagged: true)
        let properties = try metadata(tagged)
        try #require(properties[kCGImagePropertyGPSDictionary] != nil)
        try #require(properties[kCGImagePropertyExifDictionary] != nil)
        let original = try decode(tagged)
        let set = try PrintPhotoSet(images: [original], thumbnails: [jpeg(wide)])
        let renderer = FilmStillRenderer(photos: set)
        let photo = try await renderer.jpeg(at: 0, format: format)
        let image = try decode(photo)
        #expect(image.width == 1080 && image.height == format.height)
        // 가로 사진의 양쪽 끝과 중앙의 경계는 선명하다. 상단 여백에서는 두 색이 섞인다.
        #expect(try pixel(image, x: 12, y: image.height / 2).isRed)
        #expect(try pixel(image, x: 1068, y: image.height / 2).isBlue)
        #expect(try pixel(image, x: 516, y: image.height / 2).isRed)
        #expect(try pixel(image, x: 564, y: image.height / 2).isBlue)
        let blurred = try pixel(image, x: 540, y: 40)
        #expect(blurred.r > 60 && blurred.b > 60)
        let output = try metadata(photo)
        #expect(output[kCGImagePropertyGPSDictionary] == nil)
        let exif = output[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect((output[kCGImagePropertyOrientation] as? Int ?? 1) == 1)

        let mono = try decode(await renderer.jpeg(at: 0, format: format, grade: .init(style: .silver)))
        #expect(try pixel(mono, x: 120, y: image.height / 2).chroma < 10)
        #expect(try pixel(mono, x: 120, y: 40).chroma < 10)
        let multiple = FilmStillRenderer(photos: try photos(2))
        let tall = try decode(await multiple.jpeg(at: 1, format: format))
        #expect(try pixel(tall, x: 540, y: 12).isGreen)
        #expect(try pixel(tall, x: 540, y: tall.height - 12).isYellow)
        let side = try pixel(tall, x: 14, y: tall.height / 2)
        #expect(side.g > 180 && side.r > 60 && side.r < 235)
    }

    @Test func seriesAndSwatchesReadSelectedIndicesAndShareTheSinglePhotoGrade() async throws {
        let set = try photos(3)
        let renderer = FilmStillRenderer(photos: set)
        let thumbnails = try await renderer.thumbnails(count: 8)
        #expect(thumbnails == set.thumbnails)
        let selection = strip([2, 0, 1], position: 1)
        let grade = FilmGrade(style: .silver)
        let series = try await renderer.seriesJPEGs(selection, format: .feed, grade: grade)
        try #require(series.count == 3)
        for (index, frame) in selection.frames.enumerated() {
            let single = try await renderer.jpeg(at: frame.seconds, format: .feed, grade: grade)
            #expect(single == series[index])
            let rendered = try decode(single)
            #expect(try pixel(rendered, x: 380, y: 630).chroma < 10)
            let samples = try await renderer.swatches(at: frame.seconds).map(decode)
            try #require(samples.count == FilmPrint.allCases.count)
            #expect(samples.allSatisfy { $0.width == 160 && $0.height == 110 })
            let color = try pixel(samples[0], x: 24, y: 24)
            switch index {
            case 0: #expect(color.isMagenta)
            case 1: #expect(color.isRed)
            default: #expect(color.isGreen)
            }
            #expect(try pixel(samples[3], x: 24, y: 24).chroma < 10)
        }
        let combined = try decode(await renderer.stripJPEG(selection, format: .feed, grade: grade))
        for index in 0..<3 {
            let rect = FilmStripGeometry(format: .feed).rect(for: index)
            #expect(try pixel(combined, x: 280, y: Int(rect.midY)).chroma < 10)
        }
    }

    @Test func coverPrintsTheRealPageCountInTheFooter() async throws {
        let two = FilmStillRenderer(photos: try photos(2))
        let three = FilmStillRenderer(photos: try photos(3))
        let cover = PrintCover(paper: .white, title: "바다의 오후")
        let pair = try await two.seriesJPEGs(strip([1, 0]), format: .feed, cover: cover).map(decode)
        let trio = try await three.seriesJPEGs(strip([1, 0, 2]), format: .feed, cover: cover).map(decode)
        try #require(pair.count == 2 && trio.count == 3)
        #expect(try pixel(pair[0], x: 540, y: 90).isGreen)
        #expect(try pixel(pair[1], x: 90, y: 610).isRed)
        let titles = try (pair + trio).map { try mask($0, columns: 54..<800) }
        #expect(Set(titles).count == 1 && titles[0].contains(1))
        let pages = try (pair + trio).map { try mask($0, columns: 860..<940) }
        let totals = try (pair + trio).map { try mask($0, columns: 968..<1032) }
        #expect(pages[0] != pages[1] && pages[0] == pages[2])
        #expect(totals[0] == totals[1] && totals[2] == totals[4] && totals[0] != totals[2])
    }

    @Test func invalidOrPartialSelectionsNeverReuseAnEarlierPhoto() async throws {
        let renderer = FilmStillRenderer(photos: try photos(2))
        for time: Double in [-1, 2, 0.5, .nan, .infinity, .greatestFiniteMagnitude] {
            await #expect(throws: CocoaError.self) { try await renderer.jpeg(at: time, format: .story) }
            await #expect(throws: CocoaError.self) { try await renderer.swatches(at: time) }
        }
        for invalid in [strip([]), strip([0]), strip([1, 1]), strip([1, 2]), strip([0, 1, 2])] {
            await #expect(throws: CocoaError.self) { try await renderer.stripJPEG(invalid, format: .story) }
            await #expect(throws: CocoaError.self) { try await renderer.seriesJPEGs(invalid, format: .story) }
        }
        let valid = strip([0, 1])
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.seriesJPEGs(valid, format: .story)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let recovered = try await renderer.seriesJPEGs(valid, format: .story)
        #expect(recovered.count == 2)
    }

    @Test(arguments: [2, 3])
    func panoramaKeepsEveryColumnAroundEachSeamInLeftToRightOrder(count: Int) async throws {
        let context = try #require(CGContext(
            data: nil, width: 1080 * count, height: 1350, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        func stripe(_ x: Int, width: Int, brightness: Int) {
            let value = CGFloat(brightness) / 255
            context.setFillColor(red: value, green: value, blue: value, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: width, height: 1350))
        }
        let levels = [54, 130, 202]
        for index in 0..<count {
            stripe(1080 * index, width: 1080, brightness: levels[index])
        }
        // 이음새 양쪽의 한 픽셀 단위 명암 부호로 경계 중복과 누락을 구별한다.
        let pattern = [52, 174, 32, 224, 68, 200, 40, 146]
        for seam in 1..<count {
            for (offset, tone) in pattern.enumerated() {
                stripe(1080 * seam - 4 + offset, width: 1, brightness: tone)
            }
        }
        let original = try #require(context.makeImage())
        let renderer = FilmStillRenderer(photos: try PrintPhotoSet(images: [original], thumbnails: [Data([1])]))
        let result = try await renderer.panoramaJPEGs(count: count, position: 0.5, grade: .init())
        try #require(result.count == count)
        let pages = try result.map(decode)
        for (index, page) in pages.enumerated() {
            #expect(page.width == 1080 && page.height == 1350)
            for y in [0, 675, 1349] {
                let sample = try pixel(page, x: 540, y: y)
                #expect(abs(sample.g - levels[index]) < 12)
            }
        }
        for seam in 1..<count {
            for (offset, tone) in pattern.enumerated() {
                let x = 1080 * seam - 4 + offset
                let sample = try pixel(pages[x / 1080], x: x % 1080, y: 675)
                #expect(abs(sample.g - tone) < 18)
            }
        }
    }

    @Test(arguments: [2, 3])
    func panoramaCropUsesLeftOrTopAtZeroAndRightOrBottomAtOne(count: Int) async throws {
        for horizontal in [true, false] {
            let width = horizontal ? 960 : 150
            let height = horizontal ? 150 : 960
            let context = try #require(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            for index in 0..<3 {
                context.setFillColor(red: index == 0 ? 1 : 0, green: index == 1 ? 1 : 0,
                                     blue: index == 2 ? 1 : 0, alpha: 1)
                context.fill(horizontal
                    ? CGRect(x: index * 320, y: 0, width: 320, height: height)
                    : CGRect(x: 0, y: (2 - index) * 320, width: width, height: 320))
            }
            let original = try #require(context.makeImage())
            let renderer = FilmStillRenderer(photos: try PrintPhotoSet(images: [original], thumbnails: [Data([1])]))
            for position: Double in [0, 0.5, 1] {
                let pages = try await renderer.panoramaJPEGs(count: count, position: position, grade: .init())
                try #require(pages.count == count)
                for bytes in pages {
                    let value = try pixel(decode(bytes), x: 540, y: 675)
                    #expect(position == 0 ? value.isRed : position == 1 ? value.isBlue : value.isGreen)
                }
            }
        }
    }

    @Test func panoramaGradeReachesBothSidesWithoutSourceMetadata() async throws {
        let tagged = try jpeg(fixture(0), tagged: true)
        let input = try metadata(tagged)
        try #require(input[kCGImagePropertyGPSDictionary] != nil)
        let set = try PrintPhotoSet(images: [decode(tagged)], thumbnails: [tagged])
        let renderer = FilmStillRenderer(photos: set)
        let neutral = try await renderer.panoramaJPEGs(count: 2, position: 0.5, grade: .init())
        let zero = try await renderer.panoramaJPEGs(count: 2, position: 0.5, grade: .init(style: .silver, intensity: 0))
        #expect(neutral == zero)
        let graded = try await renderer.panoramaJPEGs(count: 2, position: 0.5, grade: .init(style: .silver))
        try #require(graded.count == 2 && neutral.count == 2)
        for (index, bytes) in graded.enumerated() {
            let output = try metadata(bytes)
            #expect(output[kCGImagePropertyGPSDictionary] == nil)
            let exif = output[kCGImagePropertyExifDictionary] as? [CFString: Any]
            #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
            #expect(try pixel(decode(bytes), x: 540, y: 675).chroma < 10)
            #expect(try pixel(decode(neutral[index]), x: 540, y: 675).chroma > 160)
        }
    }

    @Test func panoramaRejectsInvalidRequestsAndRecoversAfterCancellation() async throws {
        let renderer = FilmStillRenderer(photos: try photos(1))
        for invalid in [FilmStillRenderer(url: URL(fileURLWithPath: "/unused.mov")),
                        FilmStillRenderer(photos: try photos(2)), FilmStillRenderer(photos: try photos(3))] {
            await #expect(throws: CocoaError.self) {
                try await invalid.panoramaJPEGs(count: 2, position: 0.5, grade: .init())
            }
        }
        for invalid in [Int.min, 0, 1, 4, Int.max] {
            await #expect(throws: CocoaError.self) {
                try await renderer.panoramaJPEGs(count: invalid, position: 0.5, grade: .init())
            }
        }
        for invalid: Double in [-0.01, 1.01, .nan, .infinity, -.infinity] {
            await #expect(throws: CocoaError.self) {
                try await renderer.panoramaJPEGs(count: 3, position: invalid, grade: .init())
            }
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.panoramaJPEGs(count: 2, position: 0.5, grade: .init())
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let retry = try await renderer.panoramaJPEGs(count: 3, position: 0.5, grade: .init())
        #expect(retry.count == 3)
    }

    private func strip(_ indices: [Int], position: Double = 0.5) -> FilmStripSelection {
        FilmStripSelection(frames: indices.map { FilmStripFrame(seconds: Double($0), position: position) }, paper: .ink)
    }

    private func photos(_ count: Int) throws -> PrintPhotoSet {
        let images = try (0..<count).map(fixture)
        return try PrintPhotoSet(images: images, thumbnails: images.map { try jpeg($0) })
    }

    /// 가로는 왼쪽 빨강·오른쪽 파랑, 세로는 위 초록·아래 노랑, 정사각형은 자홍색.
    private func fixture(_ index: Int) throws -> CGImage {
        let width = index == 0 ? 320 : 80
        let height = index == 1 ? 320 : 80
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: index == 0 ? 0 : 1, green: index == 1 ? 1 : 0, blue: index == 1 ? 0 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if index == 0 {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        } else if index == 1 {
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        }
        return try #require(context.makeImage())
    }

    private func jpeg(_ image: CGImage, tagged: Bool = false) throws -> Data {
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil))
        let tags: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 2.0, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:02:03 04:05:06"]
        ]
        CGImageDestinationAddImage(destination, image, tagged ? tags as CFDictionary : nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func metadata(_ data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private struct Pixel {
        let r: Int, g: Int, b: Int
        var isRed: Bool { r > 190 && g < 60 && b < 60 }
        var isBlue: Bool { b > 190 && r < 60 && g < 60 }
        var isGreen: Bool { g > 190 && r < 60 && b < 60 }
        var isYellow: Bool { r > 190 && g > 190 && b < 60 }
        var isMagenta: Bool { r > 190 && b > 190 && g < 60 }
        var chroma: Int { max(r, g, b) - min(r, g, b) }
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> Pixel {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return Pixel(r: Int(rgb[0]), g: Int(rgb[1]), b: Int(rgb[2]))
    }

    private func mask(_ image: CGImage, columns: Range<Int>) throws -> Data {
        let rect = CGRect(x: columns.lowerBound, y: image.height - 137, width: columns.count, height: 100)
        let band = try #require(image.cropping(to: rect))
        let context = try #require(CGContext(data: nil, width: band.width, height: band.height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(band, in: CGRect(x: 0, y: 0, width: band.width, height: band.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var result = Data()
        for y in 0..<band.height {
            for x in 0..<band.width {
                result.append(bytes[y * context.bytesPerRow + x] < 140 ? 1 : 0)
            }
        }
        return result
    }
}
