import DesignSystem
import Foundation
import SwiftUI
import Testing
import UIKit

/// 부팅 화면 셔터를 실제로 그려 픽셀로 확인한다.
///
/// 눈으로 보려면 `TEST_RUNNER_SHUTTER_INSPECT_DIR=<폴더>` 를 주고 돌린다. 움직이는 순서대로 PNG 가 남는다.
@MainActor
struct ChalNaShutterRenderTests {
    private static let inspectDirectory = ProcessInfo.processInfo.environment["SHUTTER_INSPECT_DIR"]

    private let size = CGSize(width: 240, height: 520)
    private let paper = (r: 0xF8, g: 0xF6, b: 0xF0)
    private let ink = (r: 0x21, g: 0x1F, b: 0x1C)

    private func image(
        progress: CGFloat, size: CGSize, inverted: String = "ChalNa", movesBlades: Bool = true, scale: CGFloat = 1
    ) throws -> CGImage {
        let view = ChalNaShutterView(
            progress: progress, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: inverted),
            movesBlades: movesBlades
        )
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        return try #require(renderer.cgImage)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            // CGContext 는 아래가 원점이다. 위에서 y 번째 줄이 한 픽셀 창에 오도록 옮겨 그린다.
            context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        }
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    private func isNear(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Bool {
        abs(a.r - b.r) <= 3 && abs(a.g - b.g) <= 3 && abs(a.b - b.b) <= 3
    }

    private func bladeColors() -> [(r: Int, g: Int, b: Int)] {
        (ChalNaShutterPalette.bladeHexes + [ChalNaShutterPalette.edgeHex]).map {
            (Int(($0 >> 16) & 0xFF), Int(($0 >> 8) & 0xFF), Int($0 & 0xFF))
        }
    }

    /// 첫 프레임은 글자 없는 종이색이다. 런치 화면과 같은 그림이다.
    @Test func testFirstFrame_IsPlainPaper() throws {
        let image = try image(progress: 0, size: size)
        for y in stride(from: 0, to: image.height, by: 7) {
            for x in stride(from: 0, to: image.width, by: 7) {
                #expect(isNear(try pixel(image, x: x, y: y), paper), "(\(x), \(y))")
            }
        }
    }

    @Test func testBeforeTheShutter_PaperWithInkTitle() throws {
        let image = try image(progress: 0.45, size: size)
        #expect(isNear(try pixel(image, x: 4, y: 4), paper))
        // 가운데 줄 어딘가에 먹색 글자가 있다.
        let row = image.height / 2
        let hasInk = try (0..<image.width).contains { isNear(try pixel(image, x: $0, y: row), ink) }
        #expect(hasInk)
    }

    @Test func testShut_BladesCoverEverything() throws {
        // 닫힌 채 머무는 사이의 한가운데
        let shutAt = CGFloat((0.25 + 0.4 + 0.24 + 0.03) / ChalNaShutterTimeline.duration)
        #expect(ChalNaShutterTimeline.opening(progress: shutAt) == 0)
        let image = try image(progress: shutAt, size: size)
        let blades = bladeColors()
        for y in stride(from: 3, to: image.height, by: 13) {
            for x in stride(from: 3, to: image.width, by: 13) {
                let color = try pixel(image, x: x, y: y)
                #expect(!isNear(color, paper) && !isNear(color, ink), "(\(x), \(y)): \(color)")
                // 날개 모서리의 가는 선은 이웃 색과 섞이므로 밝기 범위로 본다.
                let low = blades.map(\.r).min()! - 3, high = blades.map(\.r).max()! + 3
                #expect((low...high).contains(color.r), "(\(x), \(y)): \(color)")
            }
        }
    }

    @Test func testAfterTheShutter_InkWithPaperTitle() throws {
        let image = try image(progress: 1, size: size)
        #expect(isNear(try pixel(image, x: 4, y: 4), ink))
        #expect(isNear(try pixel(image, x: image.width - 5, y: image.height - 5), ink))
        let row = image.height / 2
        let hasPaper = try (0..<image.width).contains { isNear(try pixel(image, x: $0, y: row), paper) }
        #expect(hasPaper)
    }

    /// 동작 줄이기: 날개가 없고, 가운데쯤에서 두 화면이 섞여 있다.
    @Test func testWithoutBlades_CrossFades() throws {
        #expect(isNear(try pixel(try image(progress: 0.45, size: size, movesBlades: false), x: 4, y: 4), paper))
        #expect(isNear(try pixel(try image(progress: 1, size: size, movesBlades: false), x: 4, y: 4), ink))
        let middle = try pixel(try image(progress: 0.75, size: size, movesBlades: false), x: 4, y: 4)
        #expect(middle.r > ink.r + 20 && middle.r < paper.r - 20, "\(middle)")
        let blades = bladeColors()
        let mid = try image(progress: 0.72, size: size, movesBlades: false)
        let corner = try pixel(mid, x: 4, y: 4), other = try pixel(mid, x: mid.width - 5, y: 4)
        // 날개가 있으면 모퉁이마다 색이 다르다. 겹침에서는 바탕이 한 색이다.
        #expect(isNear(corner, other), "\(corner) / \(other) / \(blades)")
    }

    @Test(.enabled(if: inspectDirectory != nil))
    func testInspection_WritesFrames() throws {
        let directory = URL(fileURLWithPath: try #require(Self.inspectDirectory), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let portrait = CGSize(width: 393, height: 852)
        func write(_ name: String, progress: CGFloat, size: CGSize, inverted: String = "ChalNa",
                   movesBlades: Bool = true) throws {
            let image = try image(progress: progress, size: size, inverted: inverted,
                                  movesBlades: movesBlades, scale: 2)
            let data = try #require(UIImage(cgImage: image).pngData())
            try data.write(to: directory.appendingPathComponent("\(name).png"))
        }
        let duration = ChalNaShutterTimeline.duration
        let times: [Double] = [0, 0.12, 0.45, 0.73, 0.81, 0.87, 0.92, 0.98, 1.04, 1.14, duration]
        for (index, time) in times.enumerated() {
            try write(String(format: "shutter-%02d", index), progress: CGFloat(time / duration), size: portrait)
            try write(String(format: "fade-%02d", index), progress: CGFloat(time / duration), size: portrait,
                      movesBlades: false)
        }
        try write("end-ko", progress: 1, size: portrait, inverted: "찰나")
        try write("landscape-mid", progress: CGFloat(0.81 / duration), size: CGSize(width: 852, height: 393))
        try write("landscape-end", progress: 1, size: CGSize(width: 852, height: 393))
    }
}
