import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

/// 라이브 포토카드(사진 3~4장 합본)의 렌더러 입력 검사와 출력. 칸 배치 자체는 `PrintLayoutRendererTests`가 본다.
@Suite(.serialized)
struct PhotoPrintRendererTests {
    @Test(arguments: FilmStillFormat.allCases)
    func filmRowsMatchTheVisibleCropAxis(_ format: FilmStillFormat) {
        // 필름의 세 컷은 장면을 한 방향으로만 민다(라이브 포토카드는 칸 구도를 쓴다).
        for paper in PrintPaper.allCases {
            let geometry = FilmStripGeometry(format: format, paper: paper, count: 3)
            let cells = (0..<3).map(geometry.rect(for:))
            let first = cells[0]
            #expect(first.minY == (paper == .none ? 40 : 54))
            #expect(cells[2].maxY == CGFloat(format.height - (paper == .none ? 40 : 182)))
            #expect(cells[1].minY - first.maxY == 14)
            #expect(cells.allSatisfy { $0.integral == $0 && $0.size == first.size })
            #expect(geometry.isHorizontal(aspect: 4))
            #expect(!geometry.isHorizontal(aspect: 0.25))
            #expect(!geometry.isHorizontal(aspect: 1))
            // 같은 가로 장면도 칸의 비율에 따라 잘리는 축이 다르다.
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

    @Test(arguments: [3, 4])
    func cardHasNoCopiedMetadataAndEveryPhotoInItsCell(count: Int) async throws {
        let tagged = try jpeg(fixture(0), tagged: true)
        let properties = try metadata(tagged)
        try #require(properties[kCGImagePropertyGPSDictionary] != nil)
        try #require(properties[kCGImagePropertyExifDictionary] != nil)
        let images = try [decode(tagged)] + (1..<count).map(fixture)
        let set = try PrintPhotoSet(images: images, thumbnails: images.map { try jpeg($0) })
        let renderer = FilmStillRenderer(photos: set)
        let shape = try #require(PrintLayoutShape.shapes(count: count).first)
        let selection = strip(Array(0..<count), layout: PrintLayout(shape: shape, style: .whole))
        let card = try await renderer.stripJPEG(selection, format: .story, cover: PrintCover(paper: .white))
        let image = try decode(card)
        #expect(image.width == 1080 && image.height == FilmStillFormat.story.height)
        let output = try metadata(card)
        #expect(output[kCGImagePropertyGPSDictionary] == nil)
        let exif = output[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect((output[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        // 전체 보기라 칸 가운데에 그 사진의 가운데 색이 보인다.
        let area = PrintLayoutGeometry.area(format: .story, paper: .white)
        let rects = PrintLayoutGeometry.rects(shape, aspects: set.aspects, area: area, style: .whole)
        for (index, rect) in rects.enumerated() {
            // 가로 사진은 왼쪽 빨강, 세로 사진은 아래 노랑 쪽을 본다.
            let x = index == 0 ? rect.minX + rect.width / 4 : rect.midX
            let color = try pixel(image, x: Int(x), y: Int(rect.midY) + (index == 1 ? Int(rect.height / 4) : 0))
            switch index {
            case 0: #expect(color.isRed)
            case 1: #expect(color.isYellow)
            default: #expect(color.isMagenta)
            }
        }
    }

    @Test func swatchesReadTheSelectedPhotoAndTheCardSharesTheGrade() async throws {
        let set = try photos(3)
        let renderer = FilmStillRenderer(photos: set)
        let thumbnails = try await renderer.thumbnails(count: 8)
        #expect(thumbnails == set.thumbnails)
        for index in 0..<3 {
            let samples = try await renderer.swatches(at: Double(index)).map(decode)
            try #require(samples.count == FilmPrint.allCases.count)
            #expect(samples.allSatisfy { $0.width == 160 && $0.height == 110 })
            let color = try pixel(samples[0], x: 24, y: 24)
            switch index {
            case 0: #expect(color.isRed)
            case 1: #expect(color.isGreen)
            default: #expect(color.isMagenta)
            }
            #expect(try pixel(samples[3], x: 24, y: 24).chroma < 10)
        }
        let grade = FilmGrade(style: .silver)
        let selection = strip([2, 0, 1], layout: PrintLayout(shape: .threeRows, style: .whole))
        let combined = try decode(await renderer.stripJPEG(selection, format: .feed, grade: grade))
        let area = PrintLayoutGeometry.area(format: .feed, paper: PrintCover().paper)
        let rects = PrintLayoutGeometry.rects(.threeRows, aspects: [1, 4, 0.25], area: area, style: .whole)
        for rect in rects {
            #expect(try pixel(combined, x: Int(rect.midX), y: Int(rect.midY)).chroma < 10)
        }
    }

    @Test func invalidOrPartialSelectionsNeverReuseAnEarlierPhoto() async throws {
        let renderer = FilmStillRenderer(photos: try photos(3))
        for time: Double in [-1, 3, 0.5, .nan, .infinity, .greatestFiniteMagnitude] {
            await #expect(throws: CocoaError.self) { try await renderer.swatches(at: time) }
        }
        let three = PrintLayout(shape: .threeRows)
        // 장수가 맞지 않거나, 같은 사진이 두 번이거나, 칸 모양이 없으면 그리지 않는다.
        for invalid in [strip([], layout: three), strip([0, 1], layout: PrintLayout(shape: .threeRows)),
                        strip([1, 1, 2], layout: three), strip([1, 2, 3], layout: three),
                        strip([0, 1, 2, 3], layout: PrintLayout(shape: .grid)), strip([0, 1, 2])] {
            await #expect(throws: CocoaError.self) { try await renderer.stripJPEG(invalid, format: .story) }
        }
        let valid = strip([0, 1, 2], layout: three)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.stripJPEG(valid, format: .story)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let recovered = try decode(await renderer.stripJPEG(valid, format: .story))
        #expect(recovered.width == 1080)
    }

    private func strip(_ indices: [Int], layout: PrintLayout? = nil) -> FilmStripSelection {
        var selection = FilmStripSelection(frames: indices.map { FilmStripFrame(seconds: Double($0)) }, paper: .ink)
        selection.layout = layout
        return selection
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
