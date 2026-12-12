import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

@Suite(.serialized)
struct PrintFramingRendererTests {
    @Test func axisUsesThePhotoWindowWhileKeepingBothPositions() throws {
        var framing = PrintFraming()
        #expect(framing.axis(aspect: 1, format: .story, paper: .none) == nil)
        #expect(framing.horizontal == 0.5 && framing.vertical == 0.5)
        framing = PrintFraming(fill: true, horizontal: 0.25, vertical: 0.75)
        #expect(framing.axis(aspect: 0.7, format: .story, paper: .none) == .horizontal)
        #expect(framing.axis(aspect: 0.7, format: .feed, paper: .none) == .vertical)
        #expect(framing.axis(aspect: 0.83, format: .feed, paper: .none) == .horizontal)
        #expect(framing.axis(aspect: 0.83, format: .feed, paper: .white) == .vertical)
        for aspect in [CGFloat.nan, .infinity, -1, 0] {
            #expect(framing.axis(aspect: aspect, format: .feed, paper: .white) == nil)
        }

        // 원점이 0이 아닌 원본도 중앙 쏠림 없이 한 축만 이동해야 한다.
        for format in FilmStillFormat.allCases {
            for paper in PrintPaper.allCases {
                let canvas = PrintCoverGeometry(format: format, paper: paper).photoInCoreImage
                let ratio = canvas.width / canvas.height
                #expect(framing.axis(aspect: ratio, format: format, paper: paper) == nil)
                for width in [70, 100] {
                    let rect = CGRect(x: 9, y: -7, width: width, height: 100)
                    let transform = try #require(framing.fillTransform(from: rect, to: canvas))
                    #expect(transform.a == transform.d)
                    let image = rect.applying(transform)
                    let dx = (image.width - canvas.width) * 0.25
                    let dy = (image.height - canvas.height) * 0.75
                    #expect(abs(canvas.minX - image.minX - dx) < 0.00001)
                    #expect(abs(image.maxY - canvas.maxY - dy) < 0.00001)
                }
            }
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func fillAtBeginningMiddleAndEndLeavesNoBlankEdge(_ format: FilmStillFormat) async throws {
        let renderer = try renderer([stripes(960, 120), stripes(120, 960, vertical: true)])
        for index in [0, 1] {
            for (channel, position) in [0.0, 0.5, 1.0].enumerated() {
                let framing = PrintFraming(fill: true, horizontal: index == 0 ? position : 1 - position,
                                           vertical: index == 1 ? position : 1 - position)
                let data = try await renderer.jpeg(at: Double(index), format: format, grade: .init(), framing: framing)
                let image = try decode(data, format: format)
                for x in [0, image.width - 1] {
                    for y in [0, image.height - 1] {
                        try check(image, x, y, channel: channel)
                    }
                }
                try check(image, image.width / 2, image.height / 2, channel: channel)
            }
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func defaultFitAndMatchingRatioKeepOriginalBytes(_ format: FilmStillFormat) async throws {
        let renderer = try renderer([stripes(180, 180), stripes(format.width / 10, format.height / 10)])
        let original = try await renderer.jpeg(at: 0, format: format)
        let restored = try await renderer.jpeg(at: 0, format: format, grade: .init(),
                                               framing: .init(horizontal: 1, vertical: 0))
        #expect(restored == original)
        let fill = PrintFraming(fill: true, horizontal: 1, vertical: 0)
        let square = try await renderer.jpeg(at: 0, format: format, grade: .init(), framing: fill)
        #expect(square != original)
        try check(decode(square, format: format), format.width - 1, 0, channel: 2)
        let exact = try await renderer.jpeg(at: 1, format: format)
        let unchanged = try await renderer.jpeg(at: 1, format: format, grade: .init(), framing: fill)
        #expect(unchanged == exact)
    }

    @Test func paletteSamplesOnlyVisibleGradedPixelsAndKeepsMargins() async throws {
        let renderer = try renderer([stripes(120, 960, vertical: true)])
        let cover = PrintCover(paper: .palette, title: "하늘")
        let framing = PrintFraming(fill: true, vertical: 1)
        let fit = try await renderer.jpeg(at: 0, format: .feed, grade: .init(), cover: cover)
        let fill = try await renderer.jpeg(at: 0, format: .feed, grade: .init(), cover: cover, framing: framing)
        let silver = try await renderer.jpeg(at: 0, format: .feed, grade: .init(style: .silver),
                                             cover: cover, framing: framing)
        let whole = try decode(fit, format: .feed)
        let cropped = try decode(fill, format: .feed)
        let graded = try decode(silver, format: .feed)
        for (index, x) in [216, 540, 864].enumerated() {
            // 전체 보기는 원본의 파랑·빨강·초록을 밝기순으로, 채우기는 아래의 파랑만 남긴다.
            let y = cropped.height - 148
            try check(whole, x, y, channel: [2, 0, 1][index])
            try check(cropped, x, y, channel: 2)
            for row in [y, 400] {
                let rgb = try pixel(graded, x, row)
                #expect(abs(rgb[0] - rgb[1]) < 8 && abs(rgb[1] - rgb[2]) < 8)
                #expect((50...100).contains(rgb[0]))
            }
        }
        for x in [62, 1018] {
            try check(cropped, x, 62, channel: 2)
            try check(cropped, x, 1160, channel: 2)
        }
        for (x, y) in [(20, 500), (1060, 500), (540, 20), (540, 1180)] {
            let paper = try pixel(cropped, x, y)
            #expect(paper.allSatisfy { $0 > 200 })
            #expect(paper[2] > paper[0] + 25)
        }
    }

    @Test func seriesUsesSourceIndicesAndDoesNotChangeStripPositions() async throws {
        let renderer = try renderer([stripes(960, 120), stripes(120, 960, vertical: true), stripes(180, 180)])
        let order = [2, 0, 1]
        let strip = selection(order)
        let before = try await renderer.stripJPEG(strip, format: .feed)
        var framing = [PrintFraming(fill: true, horizontal: 1), PrintFraming(fill: true, vertical: 0), .init()]
        let pages = try await renderer.seriesJPEGs(strip, format: .feed, framing: framing)
        try #require(pages.count == order.count)
        for (page, source) in order.enumerated() {
            let single = try await renderer.jpeg(at: Double(source), format: .feed, grade: .init(),
                                                 framing: framing[source])
            #expect(pages[page] == single)
        }
        framing[0].horizontal = 0.5
        let changed = try await renderer.seriesJPEGs(strip, format: .feed, framing: framing)
        try #require(changed.count == order.count)
        #expect(changed[0] == pages[0] && changed[2] == pages[2])
        try check(decode(pages[1], format: .feed), 540, 675, channel: 2)
        try check(decode(changed[1], format: .feed), 540, 675, channel: 1)
        let after = try await renderer.stripJPEG(strip, format: .feed)
        #expect(before == after)
    }

    @Test func malformedFramingAndCancellationAllowRetry() async throws {
        let renderer = try renderer([stripes(960, 120), stripes(120, 960, vertical: true)])
        let strip = selection([1, 0])
        for value in [Double.nan, .infinity, -0.1, 1.1] {
            await #expect(throws: CocoaError.self) {
                try await renderer.jpeg(at: 0, format: .story, grade: .init(),
                                        framing: .init(fill: true, horizontal: value))
            }
            await #expect(throws: CocoaError.self) {
                try await renderer.seriesJPEGs(strip, format: .story, framing: [.init(), .init(fill: true, vertical: value)])
            }
        }
        await #expect(throws: CocoaError.self) {
            try await renderer.seriesJPEGs(strip, format: .story, framing: [.init()])
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.seriesJPEGs(strip, format: .story, framing: [.init(fill: true), .init()])
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let retry = try await renderer.seriesJPEGs(strip, format: .story, framing: [.init(), .init()])
        let original = try await renderer.seriesJPEGs(strip, format: .story)
        #expect(retry == original && retry.count == 2)
    }

    private var space: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }

    private func renderer(_ images: [CGImage]) throws -> FilmStillRenderer {
        try FilmStillRenderer(photos: PrintPhotoSet(images: images, thumbnails: images.map { _ in Data([1]) }))
    }

    private func selection(_ indices: [Int]) -> FilmStripSelection {
        FilmStripSelection(frames: indices.map { .init(seconds: Double($0), position: 0.1) }, paper: .ink)
    }

    private func stripes(_ width: Int, _ height: Int, vertical: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for i in 0..<3 {
            context.setFillColor(red: i == 0 ? 1 : 0, green: i == 1 ? 1 : 0, blue: i == 2 ? 1 : 0, alpha: 1)
            context.fill(vertical
                ? CGRect(x: 0, y: (2 - i) * height / 3, width: width, height: height / 3)
                : CGRect(x: i * width / 3, y: 0, width: width / 3, height: height))
        }
        return try #require(context.makeImage())
    }

    private func decode(_ data: Data, format: FilmStillFormat) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == format.width && image.height == format.height)
        return image
    }

    private func check(_ image: CGImage, _ x: Int, _ y: Int, channel: Int) throws {
        let rgb = try pixel(image, x, y)
        #expect(rgb[channel] > 215 && rgb[(channel + 1) % 3] < 40 && rgb[(channel + 2) % 3] < 40,
                "좌표 (\(x), \(y))에서 채널 \(channel) 예상, 실제 \(rgb)")
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let crop = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return [Int(bytes[0]), Int(bytes[1]), Int(bytes[2])]
    }
}
