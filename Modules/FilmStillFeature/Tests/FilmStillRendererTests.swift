import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

struct FilmStillRendererTests {
    @Test func storyRespectsRotationAndExactFrameBoundaries() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let duration = try await renderer.duration()
        #expect(abs(duration - 1) < 0.001)

        // 서로 다른 단색으로 코딩한 네 프레임을 경계 전후와 양 끝에서 확인한다.
        for (time, expected) in [(-1.0, 0), (0.0, 0), (0.24, 0), (0.25, 1),
                                 (0.5, 2), (0.75, 3), (duration, 3), (duration + 1, 3)] {
            let frame = try decode(await renderer.jpeg(at: time, format: .story))
            #expect(frame.width == 1080 && frame.height == 1920)
            try checkFrame(frame, index: expected)
            let top = try pixel(frame, x: 540, y: 20)
            let corner = try pixel(frame, x: 1050, y: 1890)
            #expect(top.r > 180 && top.g < 60 && top.b < 60)
            #expect(corner.r > 180 && corner.g > 180 && corner.b > 180)
        }
    }

    @Test func feedKeepsSharpFilmEdgesAndBlursOnlyTheMargins() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let frame = try decode(await renderer.jpeg(at: 0, format: .feed))
        #expect(frame.width == 1080 && frame.height == 1350)

        // 중앙의 760px에는 상하 띠와 오른쪽 아래 날짜 자리에 있는 흰 표식이 모두 남는다.
        let top = try pixel(frame, x: 540, y: 12)
        let bottom = try pixel(frame, x: 540, y: 1335)
        let corner = try pixel(frame, x: 900, y: 1335)
        #expect(top.r > 180 && top.g < 60 && top.b < 60)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        #expect(corner.r > 180 && corner.g > 180 && corner.b > 180)
        let upper = try pixel(frame, x: 540, y: 663)
        let lower = try pixel(frame, x: 540, y: 687)
        #expect(upper.b > 180 && upper.g < 60)
        #expect(lower.g > 180 && lower.b < 60)

        // 양쪽 끝에서는 파랑과 초록의 경계만 자연스럽게 섞이고 검은 테두리가 생기지 않는다.
        for x in [0, 1079] {
            let side = try pixel(frame, x: x, y: 675)
            #expect(side.b > 70 && side.g > 70 && side.r < 60)
        }
    }

    @Test func thumbnailsAreSmallOrderedAndCancellableIndependentlyOfTheStill() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let empty = try await renderer.thumbnails(count: 0)
        #expect(empty.isEmpty)
        // 2칸의 중심은 각각 전체 구간의 25%, 75%이다.
        let pair = try await renderer.thumbnails(count: 2)
        try #require(pair.count == 2)
        try checkFrame(decode(pair[0]), index: 1)
        try checkFrame(decode(pair[1]), index: 3)
        let strip = try await renderer.thumbnails(count: 4)
        #expect(strip.count == 4)
        for (index, data) in strip.enumerated() {
            let frame = try decode(data)
            #expect(frame.width <= 144 && frame.height <= 256)
            try checkFrame(frame, index: index)
        }

        let previous = Task { try await renderer.thumbnails(count: 128) }
        previous.cancel()
        await #expect(throws: CancellationError.self) { try await previous.value }
        let selected = try decode(await renderer.jpeg(at: 0.51, format: .story))
        try checkFrame(selected, index: 2)
    }

    @Test func damagedOrMissingMovieNeverProducesAPhoto() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        for damaged in [false, true] {
            if damaged { try Data("corrupt".utf8).write(to: url) }
            let renderer = FilmStillRenderer(url: url)
            await #expect(throws: (any Error).self) { try await renderer.duration() }
            await #expect(throws: (any Error).self) { try await renderer.jpeg(at: 0, format: .feed) }
            await #expect(throws: (any Error).self) { try await renderer.thumbnails(count: 3) }
        }
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func checkFrame(_ image: CGImage, index: Int) throws {
        let color = try pixel(image, x: image.width / 2, y: image.height / 4)
        // H.264와 JPEG의 색 공간 변환 뒤에도 같은 프레임인지 채널 간 차이로 판정한다.
        let greenOverRed = Int(color.g) - Int(color.r)
        switch index {
        case 0: #expect(color.r < 60 && color.g < 60 && color.b > 180, "blue: \(color)")
        case 1: #expect(greenOverRed > 140 && color.g > 180 && color.b < 60, "green: \(color)")
        case 2: #expect(color.r > 180 && color.g < 60 && color.b > 180, "magenta: \(color)")
        case 3: #expect(greenOverRed > 140 && color.g > 180 && color.b > 180, "cyan: \(color)")
        default: Issue.record("Unexpected frame index")
        }
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (rgb[0], rgb[1], rgb[2])
    }

    /// 가로 영상의 회전 메타데이터를 적용하면 180×320 세로 장면이 된다. 오디오 트랙은 없다.
    private func movie() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer { if writer.status != .completed { try? FileManager.default.removeItem(at: url) } }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false],
        ])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        let colors: [UInt32] = [0xFF0000FF, 0xFF00FF00, 0xFFFF00FF, 0xFF00FFFF]
        for (index, color) in colors.enumerated() {
            while !input.isReadyForMoreMediaData {
                try #require(writer.status == .writing)
                try await Task.sleep(for: .milliseconds(1))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let frame = try #require(buffer)
            try paint(frame, color: color)
            let time = CMTime(value: Int64(index), timescale: 4)
            try #require(adaptor.append(frame, withPresentationTime: time))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }

    private func paint(_ frame: CVPixelBuffer, color: UInt32) throws {
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(frame))
        for y in 0..<180 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<320 {
                row[x] = switch x {
                case ..<32: 0xFFFF0000
                case ..<160: color
                case ..<288: 0xFF00FF00
                case 300... where y < 20: 0xFFFFFFFF
                default: 0xFFFFFF00
                }
            }
        }
    }
}
