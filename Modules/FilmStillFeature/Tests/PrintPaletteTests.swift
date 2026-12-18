import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

@Suite(.serialized)
struct PrintPaletteTests {
    typealias RGB = PrintPalette.RGB
    private let black = RGB(r: 0, g: 0, b: 0)
    private let white = RGB(r: 255, g: 255, b: 255)
    private let red = RGB(r: 255, g: 0, b: 0)
    private let green = RGB(r: 0, g: 255, b: 0)
    private let blue = RGB(r: 0, g: 0, b: 255)
    private let yellow = RGB(r: 255, g: 255, b: 0)
    private let magenta = RGB(r: 255, g: 0, b: 255)
    private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    @Test func usesObservedSamplesOnlyIncludingSolidBlackAndWhite() throws {
        let context = CIContext()
        for color in [black, white, red, RGB(r: 85, g: 152, b: 163)] {
            let image = CIImage(cgImage: try fixture([color]))
                .transformed(by: CGAffineTransform(translationX: 54, y: 182))
            let palette = try PrintPalette(photos: [image], context: context, colorSpace: space)
            #expect(palette.colors.count == 3 && Set(palette.colors.map(\.bucket)).count == 1)
            for strip in palette.colors { close(strip, color, tolerance: 2) }
            let second = try PrintPalette(photos: [image], context: context, colorSpace: space)
            #expect(palette == second)
        }
        let duo = try PrintPalette(photos: [CIImage(cgImage: fixture([red, blue]))],
                                   context: context, colorSpace: space)
        try #require(duo.colors.count == 3)
        close(duo.colors[0], blue, tolerance: 2)
        close(duo.colors[2], red, tolerance: 2)
        #expect(duo.colors[1] == duo.colors[0] || duo.colors[1] == duo.colors[2])
        #expect(throws: CocoaError.self) {
            try PrintPalette(photos: [], context: context, colorSpace: space)
        }
        #expect(throws: CocoaError.self) {
            try PrintPalette(photos: [CIImage.empty()], context: context, colorSpace: space)
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func exactRibbonBoundsBeforeJPEGCompression(_ format: FilmStillFormat) throws {
        let context = CIContext()
        let photo = CIImage(cgImage: try fixture([green, red, blue]))
        let palette = try PrintPalette(photos: [photo], context: context, colorSpace: space)
        try #require(palette.colors.count == 3)
        for (actual, expected) in zip(palette.colors, [blue, red, green]) { close(actual, expected, tolerance: 2) }
        let cover = PrintCover(paper: .palette)
        let rendered = try cover.background(format: format, palette: palette)
        let sheet = try #require(rendered)
        let footer = format.height - 182
        func read(_ x: Int, _ y: Int) -> RGB {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                context.render(sheet, toBitmap: base, rowBytes: 4,
                               bounds: CGRect(x: x, y: format.height - (footer + y) - 1, width: 1, height: 1),
                               format: .RGBA8, colorSpace: space)
            }
            return RGB(r: Int(bytes[0]), g: Int(bytes[1]), b: Int(bytes[2]))
        }
        for y in [22, 36, 45] {
            for (x, color) in [(54, blue), (377, blue), (378, red), (701, red), (702, green), (1025, green)] {
                close(read(x, y), color, tolerance: 2)
            }
        }
        let paper = read(0, 0)
        #expect(paper.r > 210 && paper.r < 250)
        for (x, y) in [(53, 34), (1026, 34), (540, 21), (540, 46), (540, 95)] {
            #expect(read(x, y) == paper)
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func singlePrintSamplesTheGradedPhotoAndKeepsTheOtherPapers(_ format: FilmStillFormat) async throws {
        // 필름의 한 컷과 같은 경로다. 사진 묶음은 3장부터라 같은 사진 셋을 넣고 첫 장을 그린다.
        let input = try fixture([green, red, blue], width: 1080, height: 1920)
        let renderer = try renderer([input, input, input])
        let cover = PrintCover(paper: .palette, title: "제주의 오후 Summer 日本の夏")
        let photo = try await renderer.jpeg(at: 0, format: format, grade: .init(), cover: cover)
        let retry = try await renderer.jpeg(at: 0, format: format, grade: .init(style: .silver, intensity: 0), cover: cover)
        #expect(photo == retry)
        let image = try decode(photo)
        #expect(image.width == 1080 && image.height == format.height)
        try checkBand(image, expected: [blue, red, green])
        let gray = try decode(await renderer.jpeg(at: 0, format: format, grade: .init(style: .silver), cover: cover))
        for x in [216, 540, 864] {
            let color = try pixel(gray, x, gray.height - 148)
            #expect(max(color.r, color.g, color.b) - min(color.r, color.g, color.b) < 10)
        }
        let original = try await renderer.jpeg(at: 0, format: format)
        let hidden = try await renderer.jpeg(at: 0, format: format, grade: .init(), cover: .init(title: "제목"))
        #expect(original == hidden)
        for paper in [PrintPaper.white, .ink] {
            let plain = try decode(await renderer.jpeg(at: 0, format: format, grade: .init(), cover: .init(paper: paper)))
            let gap = try pixel(plain, 540, plain.height - 154)
            #expect(paper == .white ? gap.r > 235 : gap.r < 55)
            let line = try pixel(plain, 540, plain.height - 146)
            #expect(line.r > 85 && line.r < 205)
            for x in [320, 540, 760] {
                close(try pixel(image, x, 630), try pixel(plain, x, 630))
            }
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func cardUsesTheVisibleCropOfEachCellFromFirstToLast(_ format: FilmStillFormat) async throws {
        let wide = try fixture([red, blue], width: 768, height: 96)
        let tall = try fixture([green, yellow], width: 96, height: 768, vertical: true)
        let images = [wide, tall, try fixture([magenta]), try fixture([black])]
        let cover = PrintCover(paper: .palette)
        for count in 3...4 {
            let renderer = try renderer(Array(images.prefix(count)))
            let shape: PrintLayoutShape = count == 3 ? .threeRows : .fourRows
            let aspects = images.prefix(count).map { CGFloat($0.width) / CGFloat($0.height) }
            let rects = PrintLayoutGeometry.rects(shape, aspects: aspects,
                                                  area: PrintLayoutGeometry.area(format: format, paper: .palette), style: .fill)
            // 칸을 키워 양 끝(0·1)으로 옮기면 보이는 쪽 색만 팔레트에 들어간다.
            // 채우기는 모든 칸을 같은 축으로만 자르므로, 가로·세로 사진 둘 다 자르도록 2.5배로 키운다.
            for position: Double in [0, 1] {
                var selection = strip(Array(0..<count), layout: PrintLayout(shape: shape))
                for index in selection.frames.indices {
                    selection.frames[index].cell = PrintCellFraming(zoom: 2.5, x: position, y: position)
                }
                let image = try decode(await renderer.stripJPEG(selection, format: format, cover: cover))
                let colors = position == 0 ? [red, green, magenta, black] : [blue, yellow, magenta, black]
                try checkBand(image, expected: Array(colors.prefix(count)))
                for index in 0..<count {
                    close(try pixel(image, Int(rects[index].midX), Int(rects[index].midY)), colors[index])
                }
                let paper = try pixel(image, 12, 120)
                #expect(min(paper.r, paper.g, paper.b) > 200)
                close(try pixel(image, Int(rects[0].midX), Int(rects[0].maxY) + 7), paper)
            }
            let silver = try decode(await renderer.stripJPEG(strip(Array(0..<count), layout: PrintLayout(shape: shape)),
                                                              format: format, grade: .init(style: .silver), cover: cover))
            let neutral = try pixel(silver, 216, silver.height - 148)
            #expect(abs(neutral.r - neutral.g) < 8 && abs(neutral.b - neutral.g) < 8)
        }
    }

    @Test func eachPageGetsItsOwnThreeColorsTitleAndSequenceNumber() async throws {
        let inputs = [[green, red, blue], [white, black, yellow], [magenta, magenta, magenta]]
        let renderer = try renderer(inputs.map { try fixture($0) })
        let cover = PrintCover(paper: .palette, title: String(repeating: "서울・東京・Sea", count: 4))
        let pages = try await renderer.seriesJPEGs(strip([2, 1, 0]), format: .feed, cover: cover)
        let expected = [[magenta, magenta, magenta], [black, yellow, white], [blue, red, green]]
        try #require(pages.count == 3)
        var numbers = Set<Data>()
        for (page, bytes) in pages.enumerated() {
            let image = try decode(bytes)
            try checkBand(image, expected: expected[page])
            let label = try mask(image, columns: 54..<804)
            let gap = try mask(image, columns: 804..<860)
            let number = try mask(image, columns: 860..<1026)
            #expect(label.contains(1) && !gap.contains(1) && number.contains(1))
            numbers.insert(number)
        }
        #expect(numbers.count == 3)
    }

    @Test func cancelledPaletteDoesNotAffectLaterRequests() async throws {
        let renderer = try renderer([fixture([red]), fixture([blue]), fixture([magenta])])
        let cover = PrintCover(paper: .palette)
        let choice = strip([1, 0, 2], layout: PrintLayout(shape: .threeRows))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.stripJPEG(choice, format: .feed, cover: cover)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let retry = try decode(await renderer.stripJPEG(choice, format: .feed, cover: cover))
        try checkBand(retry, expected: [blue, red, magenta])
        let paper = try pixel(retry, 10, 90)
        #expect(paper.r > paper.g + 10 && paper.b > paper.g + 10)
        let empty = try mask(retry, columns: 0..<1080)
        #expect(!empty.contains(1))
    }

    private func renderer(_ images: [CGImage]) throws -> FilmStillRenderer {
        let photos = try PrintPhotoSet(images: images, thumbnails: images.map { _ in Data([1]) })
        return FilmStillRenderer(photos: photos)
    }

    private func strip(_ indices: [Int], position: Double = 0, layout: PrintLayout? = nil) -> FilmStripSelection {
        var selection = FilmStripSelection(frames: indices.map { .init(seconds: Double($0), position: position) },
                                           paper: .ink)
        selection.layout = layout
        return selection
    }

    private func fixture(_ colors: [RGB], width: Int = 360, height: Int = 180,
                         vertical: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for (index, color) in colors.enumerated() {
            context.setFillColor(color.color)
            let size = (vertical ? height : width) / colors.count
            context.fill(vertical
                ? CGRect(x: 0, y: height - (index + 1) * size, width: width, height: size)
                : CGRect(x: index * size, y: 0, width: size, height: height))
        }
        return try #require(context.makeImage())
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func checkBand(_ image: CGImage, expected: [RGB]) throws {
        let width = 972 / expected.count
        for (index, color) in expected.enumerated() {
            let x = 54 + index * width
            for column in [x + 9, x + width / 2, x + width - 9] {
                close(try pixel(image, column, image.height - 148), color)
            }
        }
    }

    private func close(_ actual: RGB, _ expected: RGB, tolerance: Int = 14) {
        let error = max(abs(actual.r - expected.r), abs(actual.g - expected.g), abs(actual.b - expected.b))
        #expect(error <= tolerance, "실제 \(actual), 예상 \(expected)")
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> RGB {
        let crop = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return RGB(r: Int(rgb[0]), g: Int(rgb[1]), b: Int(rgb[2]))
    }

    private func mask(_ image: CGImage, columns: Range<Int>) throws -> Data {
        let frame = CGRect(x: columns.lowerBound, y: image.height - 128, width: columns.count, height: 88)
        let crop = try #require(image.cropping(to: frame))
        let context = try #require(CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var result = Data()
        for y in 0..<crop.height {
            for x in 0..<crop.width {
                result.append(bytes[y * context.bytesPerRow + x] < 140 ? 1 : 0)
            }
        }
        return result
    }
}
