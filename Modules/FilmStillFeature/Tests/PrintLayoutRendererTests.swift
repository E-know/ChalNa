import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

/// 실제 렌더러로 라이브 포토카드 합본을 그려 칸·여백·칸 구도·사진별 색감을 픽셀로 확인한다.
@Suite(.serialized)
struct PrintLayoutRendererTests {
    private enum Fill { case red, green, blue, yellow }

    @Test(arguments: FilmStillFormat.allCases)
    func threeRowsFillUsesTheFilmStripCellsForMatchingAspects(_ format: FilmStillFormat) async throws {
        for paper in [PrintPaper.none, .white] {
            let photos = try PrintPhotoSet(images: [solid(.red), solid(.green), solid(.blue)].map { try $0() },
                                           thumbnails: [Data([1]), Data([2]), Data([3])])
            let renderer = FilmStillRenderer(photos: photos)
            let area = PrintLayoutGeometry.area(format: format, paper: paper)
            let rects = PrintLayoutGeometry.rects(.threeRows, aspects: photos.aspects, area: area, style: .fill)
            // 필름의 세 컷과 같은 칸이다(예전 합본과 같은 이미지).
            let film = FilmStripGeometry(format: format, paper: paper, count: 3)
            for (index, rect) in rects.enumerated() {
                let cell = film.rect(for: index)
                #expect(abs(rect.minX - cell.minX) <= 1 && abs(rect.maxX - cell.maxX) <= 1)
                #expect(abs(rect.minY - cell.minY) <= 1 && abs(rect.maxY - cell.maxY) <= 1)
            }
            let image = try decode(await renderer.stripJPEG(strip(3, layout: PrintLayout(shape: .threeRows)),
                                                            format: format, cover: PrintCover(paper: paper)))
            #expect(try pixel(image, rects[0].midX, rects[0].midY).isRed)
            #expect(try pixel(image, rects[1].midX, rects[1].midY).isGreen)
            #expect(try pixel(image, rects[2].midX, rects[2].midY).isBlue)
        }
    }

    @Test(arguments: PrintLayoutShape.shapes(count: 4))
    func everyFourPhotoShapePutsEachPhotoInItsOwnCell(_ shape: PrintLayoutShape) async throws {
        let images = try [solid(.red, 160, 120)(), solid(.green, 120, 160)(), solid(.blue, 160, 120)(),
                          solid(.yellow, 120, 160)()]
        let photos = try PrintPhotoSet(images: images, thumbnails: [Data([1]), Data([2]), Data([3]), Data([4])])
        let renderer = FilmStillRenderer(photos: photos)
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        for style in PrintLayoutStyle.allCases {
            let rects = PrintLayoutGeometry.rects(shape, aspects: photos.aspects, area: area, style: style)
            try #require(rects.count == 4)
            var selection = strip(4, layout: PrintLayout(shape: shape, style: style))
            selection.paper = .ink
            let image = try decode(await renderer.stripJPEG(selection, format: .story, cover: PrintCover()))
            #expect(try pixel(image, rects[0].midX, rects[0].midY).isRed)
            #expect(try pixel(image, rects[1].midX, rects[1].midY).isGreen)
            #expect(try pixel(image, rects[2].midX, rects[2].midY).isBlue)
            #expect(try pixel(image, rects[3].midX, rects[3].midY).isYellow)
        }
    }

    @Test func eachPhotoLandsInItsCellWithPaperBetweenThem() async throws {
        let images = try [solid(.red, 40, 30)(), solid(.green, 30, 40)(), solid(.blue, 30, 40)()]
        let photos = try PrintPhotoSet(images: images, thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        for style in PrintLayoutStyle.allCases {
            let rects = PrintLayoutGeometry.rects(.oneOverTwo, aspects: photos.aspects, area: area, style: style)
            var selection = strip(3, layout: PrintLayout(shape: .oneOverTwo, style: style))
            selection.paper = .ink
            let image = try decode(await renderer.stripJPEG(selection, format: .story, cover: PrintCover()))
            #expect(try pixel(image, rects[0].midX, rects[0].midY).isRed)
            #expect(try pixel(image, rects[1].midX, rects[1].midY).isGreen)
            #expect(try pixel(image, rects[2].midX, rects[2].midY).isBlue)
            // 위 칸과 아래 칸 사이, 아래 두 칸 사이는 종이다.
            #expect(try pixel(image, rects[0].midX, rects[0].maxY + 7).isDark)
            #expect(try pixel(image, rects[1].maxX + 7, rects[1].midY).isDark)
            if style == .whole {
                // 전체 보기는 사진이 잘리지 않고 덩어리 바깥에 종이가 보인다.
                let block = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
                #expect(block.minY > area.minY + 20 || block.minX > area.minX + 20)
                let outside = block.minY > area.minY + 20 ? CGPoint(x: 540, y: block.minY - 10)
                                                         : CGPoint(x: block.minX - 10, y: block.midY)
                #expect(try pixel(image, outside.x, outside.y).isDark)
            } else {
                #expect(rects[0].minY == area.minY && rects[2].maxY == area.maxY)
            }
        }
    }

    @Test func cellFramingZoomsAndMovesOnlyThatCell() async throws {
        // 가로 사진: 왼쪽 빨강·오른쪽 파랑. 세로 사진: 위 초록·아래 노랑.
        let photos = try PrintPhotoSet(images: [split(horizontal: true), split(horizontal: false), solid(.blue)()],
                                       thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        let rects = PrintLayoutGeometry.rects(.threeRows, aspects: photos.aspects, area: area, style: .fill)
        func render(_ first: PrintCellFraming, _ second: PrintCellFraming) async throws -> CGImage {
            var selection = strip(3, layout: PrintLayout(shape: .threeRows))
            selection.frames[0].cell = first
            selection.frames[1].cell = second
            return try decode(await renderer.stripJPEG(selection, format: .story, cover: PrintCover()))
        }
        // 채우기는 덩어리를 영역에 맞춰 늘리므로 위 칸은 사진보다 더 납작해져 위아래만 넘친다.
        // 2배로 키우면 좌우도 넘쳐 x가 칸 안의 사진을 옮긴다.
        let left = try await render(PrintCellFraming(zoom: 2, x: 0), PrintCellFraming(y: 0))
        #expect(try pixel(left, rects[0].midX, rects[0].midY).isRed)
        #expect(try pixel(left, rects[1].midX, rects[1].midY).isGreen)
        #expect(try pixel(left, rects[2].midX, rects[2].midY).isBlue)
        let right = try await render(PrintCellFraming(zoom: 2, x: 1), PrintCellFraming(y: 1))
        #expect(try pixel(right, rects[0].midX, rects[0].midY).isBlue)
        #expect(try pixel(right, rects[1].midX, rects[1].midY).isYellow)
        // 2배로 키우고 가운데에 두면 칸 가장자리까지 경계 양쪽 색만 보인다.
        let zoomed = try await render(PrintCellFraming(zoom: 2), PrintCellFraming())
        #expect(try pixel(zoomed, rects[0].minX + 6, rects[0].midY).isRed)
        #expect(try pixel(zoomed, rects[0].maxX - 6, rects[0].midY).isBlue)
        // 유효하지 않은 칸 구도는 그리지 않는다.
        var invalid = strip(3, layout: PrintLayout(shape: .threeRows))
        invalid.frames[0].cell = PrintCellFraming(zoom: 9)
        await #expect(throws: (any Error).self) {
            try await renderer.stripJPEG(invalid, format: .story, cover: PrintCover())
        }
    }

    @Test func photoColorAppliesOnlyToItsOwnCell() async throws {
        let images = try [solid(.red)(), solid(.green)(), solid(.blue)()]
        let photos = try PrintPhotoSet(images: images, thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        var selection = strip(3, layout: PrintLayout(shape: .threeRows))
        selection.frames[1].grade = FilmGrade(style: .silver)
        let area = PrintLayoutGeometry.area(format: .feed, paper: .none)
        let rects = PrintLayoutGeometry.rects(.threeRows, aspects: photos.aspects, area: area, style: .fill)
        let image = try decode(await renderer.stripJPEG(selection, format: .feed, cover: PrintCover()))
        #expect(try pixel(image, rects[0].midX, rects[0].midY).isRed)
        #expect(try pixel(image, rects[1].midX, rects[1].midY).chroma < 20)
        #expect(try pixel(image, rects[2].midX, rects[2].midY).isBlue)
    }

    @Test func rendererFollowsOnlyNewerRevisionsOfItsOwnSet() async throws {
        let original = try PrintPhotoSet(images: [solid(.red)(), solid(.green)(), solid(.blue)()],
                                         thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: original)
        let area = PrintLayoutGeometry.area(format: .feed, paper: .none)
        let top = PrintLayoutGeometry.rects(.threeRows, aspects: original.aspects, area: area, style: .fill)[0]
        func firstCell() async throws -> Pixel {
            let card = try decode(await renderer.stripJPEG(strip(3, layout: PrintLayout(shape: .threeRows)),
                                                           format: .feed, cover: PrintCover()))
            return try pixel(card, top.midX, top.midY)
        }
        var moved = original
        let didMove = moved.move(from: 1, to: 0)
        #expect(didMove)
        await renderer.update(photos: moved)
        #expect(try await firstCell().isGreen)
        // 같은 묶음의 옛 판과 다른 묶음은 받지 않는다.
        await renderer.update(photos: original)
        let other = try PrintPhotoSet(images: [solid(.yellow)(), solid(.yellow)(), solid(.yellow)()],
                                      thumbnails: [Data([4]), Data([4]), Data([4])])
        await renderer.update(photos: other)
        #expect(try await firstCell().isGreen)
    }

    // MARK: - 보조

    private func strip(_ count: Int, layout: PrintLayout?) -> FilmStripSelection {
        var selection = FilmStripSelection(frames: (0..<count).map { FilmStripFrame(seconds: Double($0)) }, paper: .light)
        selection.layout = layout
        return selection
    }

    private func solid(_ fill: Fill, _ width: Int = 160, _ height: Int = 120) -> () throws -> CGImage {
        {
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            switch fill {
            case .red: context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            case .green: context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            case .blue: context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            case .yellow: context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
            }
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return try #require(context.makeImage())
        }
    }

    /// 가로 320×80은 왼쪽 빨강·오른쪽 파랑, 세로 80×320은 위 초록·아래 노랑.
    private func split(horizontal: Bool) throws -> CGImage {
        let width = horizontal ? 320 : 80
        let height = horizontal ? 80 : 320
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        if horizontal {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        } else {
            // CGContext는 아래가 원점이다. 위쪽 절반이 초록이 되게 칠한다.
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
            context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        }
        return try #require(context.makeImage())
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private struct Pixel {
        let r: Int, g: Int, b: Int
        var isRed: Bool { r > 190 && g < 70 && b < 70 }
        var isBlue: Bool { b > 190 && r < 70 && g < 70 }
        var isGreen: Bool { g > 190 && r < 70 && b < 70 }
        var isYellow: Bool { r > 190 && g > 190 && b < 70 }
        var isDark: Bool { max(r, g, b) < 70 }
        var chroma: Int { max(r, g, b) - min(r, g, b) }
    }

    private func pixel(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) throws -> Pixel {
        let rgb = try bytes(image)
        let offset = (Int(y) * image.width + Int(x)) * 4
        return Pixel(r: Int(rgb[offset]), g: Int(rgb[offset + 1]), b: Int(rgb[offset + 2]))
    }

    private func bytes(_ image: CGImage) throws -> [UInt8] {
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pointer = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: pointer, count: image.width * image.height * 4))
    }
}
