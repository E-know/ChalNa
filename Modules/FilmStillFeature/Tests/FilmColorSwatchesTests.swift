import CoreGraphics
import Foundation
import ImageIO
import Models
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

struct FilmColorSwatchesTests {
    @Test(arguments: [900, 1280])
    func firstFrameIsCenterFilledAndGradedInPickerOrder(height: Int) async throws {
        let source = try firstFrame(height: height)
        let data = try await FilmColorSwatches.make(jpeg: source)
        try #require(FilmPrint.allCases == [.original, .sunset, .tide, .silver])
        try #require(data.count == FilmPrint.allCases.count)
        let images = try data.map(decode)
        #expect(images.allSatisfy { $0.width == 160 && $0.height == 110 })
        // 상하의 빨간 표시는 잘리고 중앙의 회색 면이 견본 위아래까지 채워진다.
        for y in [6, 55, 103] {
            let sample = try pixel(images[0], x: 32, y: y)
            #expect(abs(sample.r - 128) < 12 && abs(sample.g - 128) < 12 && abs(sample.b - 128) < 12)
        }
        let warm = try pixel(images[1], x: 32, y: 55)
        let cool = try pixel(images[2], x: 32, y: 55)
        #expect(warm.r - warm.b > 12 && cool.b - cool.r > 12)
        let blue = try pixel(images[0], x: 132, y: 55)
        let silver = try pixel(images[3], x: 132, y: 55)
        #expect(blue.b > 190 && blue.r < 55 && blue.g < 55)
        #expect(max(silver.r, silver.g, silver.b) - min(silver.r, silver.g, silver.b) < 8)
    }

    @Test func invalidInputNeverReturnsPartialSamples() async throws {
        let jpeg = try firstFrame()
        let png = try firstFrame(type: .png)
        for input in [Data(), Data([0xff, 0xd8, 0xff, 0xd9]), Data(jpeg.dropLast(2)), png] {
            await #expect(throws: CocoaError.self) { try await FilmColorSwatches.make(jpeg: input) }
        }
    }

    @Test func cancelledRequestDoesNotAffectOtherConcurrentFrames() async throws {
        let blue = try firstFrame()
        let green = try firstFrame(height: 900, green: true)
        async let first = FilmColorSwatches.make(jpeg: blue)
        async let second = FilmColorSwatches.make(jpeg: green)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await FilmColorSwatches.make(jpeg: green)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let (firstImages, secondImages) = try await (first, second)
        try #require(firstImages.count == 4 && secondImages.count == 4)
        let a = try pixel(decode(firstImages[0]), x: 132, y: 55)
        let b = try pixel(decode(secondImages[0]), x: 132, y: 55)
        #expect(a.b > 190 && a.g < 55 && b.g > 190 && b.b < 55)
        let reopened = try await FilmColorSwatches.make(jpeg: blue)
        #expect(reopened == firstImages)
    }

    private func firstFrame(height: Int = 1280, green: Bool = false, type: UTType = .jpeg) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 720, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 720, height: height))
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: height / 6, width: 480, height: height * 2 / 3))
        context.setFillColor(red: 0, green: green ? 1 : 0, blue: green ? 0 : 1, alpha: 1)
        context.fill(CGRect(x: 480, y: height / 6, width: 240, height: height * 2 / 3))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int) {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }
}
