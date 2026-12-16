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
        progress: CGFloat, size: CGSize, inverted: String = "ChalNa", movesBlades: Bool = true, scale: CGFloat = 1,
        blades: Int = ChalNaShutter.bladeCount
    ) throws -> CGImage {
        let view = ChalNaShutterView(
            progress: progress, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: inverted),
            movesBlades: movesBlades, blades: blades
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

    private func progress(at seconds: Double) -> CGFloat {
        CGFloat(seconds / ChalNaShutterTimeline.duration)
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
        // 날개가 움직이기 직전. 시간표가 바뀌어도 닫히기 전이 되도록 시각에서 값을 구한다.
        let image = try image(progress: progress(at: ChalNaShutterTimeline.closeStart), size: size)
        #expect(isNear(try pixel(image, x: 4, y: 4), paper))
        // 가운데 줄 어딘가에 먹색 글자가 있다.
        let row = image.height / 2
        let hasInk = try (0..<image.width).contains { isNear(try pixel(image, x: $0, y: row), ink) }
        #expect(hasInk)
    }

    /// 다 닫힌 사이에는 날개만 보인다. 화면이 뒤집히기 직전과 직후의 그림이 같아야 뒤집힘이 보이지 않는다.
    @Test func testShut_BladesHideTheFlip() throws {
        let before = progress(at: ChalNaShutterTimeline.shutStart + 0.01)
        let after = progress(at: ChalNaShutterTimeline.openStart - 0.01)
        #expect(ChalNaShutterTimeline.opening(progress: before) == 0)
        #expect(ChalNaShutterTimeline.opening(progress: after) == 0)
        #expect(!ChalNaShutterTimeline.isInverted(progress: before))
        #expect(ChalNaShutterTimeline.isInverted(progress: after))
        let paperSide = try image(progress: before, size: size), inkSide = try image(progress: after, size: size)
        let brightest = Int((ChalNaShutterPalette.edgeHex >> 16) & 0xFF) + 3
        var tones = Set<Int>()
        for y in stride(from: 1, to: paperSide.height, by: 9) {
            for x in stride(from: 1, to: paperSide.width, by: 9) {
                let color = try pixel(paperSide, x: x, y: y)
                #expect(color == (try pixel(inkSide, x: x, y: y)), "(\(x), \(y))")
                #expect(color.r <= brightest, "(\(x), \(y)): \(color)")
                tones.insert(color.r)
            }
        }
        // 날개는 한 색으로 칠한 면이 아니다. 끝에서 뿌리로 어두워지고 이웃 날개의 그림자를 받는다.
        #expect(tones.count >= 8, "\(tones.sorted())")
    }

    /// 닫히는 중에는 가운데가 뚫려 있고 화면 모퉁이는 날개에 덮여 있다.
    @Test func testClosing_HoleInTheMiddleAndBladesAtTheCorners() throws {
        let seconds = ChalNaShutterTimeline.closeStart
            + (ChalNaShutterTimeline.shutStart - ChalNaShutterTimeline.closeStart) * 0.8
        let image = try image(progress: progress(at: seconds), size: size)
        #expect(isNear(try pixel(image, x: image.width / 2, y: image.height / 2 - 40), paper))
        for (x, y) in [(3, 3), (image.width - 4, 3), (3, image.height - 4), (image.width - 4, image.height - 4)] {
            #expect(try pixel(image, x: x, y: y).r < 0x80, "(\(x), \(y))")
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
        let start = progress(at: ChalNaShutterTimeline.closeStart)
        #expect(isNear(try pixel(try image(progress: start, size: size, movesBlades: false), x: 4, y: 4), paper))
        #expect(isNear(try pixel(try image(progress: 1, size: size, movesBlades: false), x: 4, y: 4), ink))
        let mid = try image(progress: (start + 1) / 2, size: size, movesBlades: false)
        let corner = try pixel(mid, x: 4, y: 4), other = try pixel(mid, x: mid.width - 5, y: mid.height - 5)
        #expect(corner.r > ink.r + 20 && corner.r < paper.r - 20, "\(corner)")
        // 날개가 있으면 자리마다 밝기가 다르다. 겹침에서는 바탕이 한 색이다.
        #expect(isNear(corner, other), "\(corner) / \(other)")
    }

    @Test(.enabled(if: inspectDirectory != nil))
    func testInspection_WritesFrames() throws {
        let directory = URL(fileURLWithPath: try #require(Self.inspectDirectory), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let portrait = CGSize(width: 393, height: 852)
        func write(_ name: String, at seconds: Double, size: CGSize = portrait, inverted: String = "ChalNa",
                   movesBlades: Bool = true, blades: Int = ChalNaShutter.bladeCount) throws {
            let image = try image(progress: progress(at: seconds), size: size, inverted: inverted,
                                  movesBlades: movesBlades, scale: 2, blades: blades)
            let data = try #require(UIImage(cgImage: image).pngData())
            try data.write(to: directory.appendingPathComponent("\(name).png"))
        }
        let closeStart = ChalNaShutterTimeline.closeStart, shutStart = ChalNaShutterTimeline.shutStart
        let openStart = ChalNaShutterTimeline.openStart, duration = ChalNaShutterTimeline.duration
        func closing(_ x: Double) -> Double { closeStart + (shutStart - closeStart) * x }
        func opening(_ x: Double) -> Double { openStart + (duration - openStart) * x }
        let times: [Double] = [
            0, closeStart, closing(0.4), closing(0.6), closing(0.78), closing(0.92), shutStart + 0.01,
            openStart - 0.01, opening(0.06), opening(0.16), opening(0.3), opening(0.5), duration,
        ]
        for (index, time) in times.enumerated() {
            try write(String(format: "shutter-%02d", index), at: time)
            try write(String(format: "four-%02d", index), at: time, blades: 4)
        }
        for (index, time) in [closeStart, closing(0.6), shutStart, opening(0.3), duration].enumerated() {
            try write(String(format: "fade-%02d", index), at: time, movesBlades: false)
        }
        try write("end-ko", at: duration, inverted: "찰나")
        try write("landscape-mid", at: closing(0.78), size: CGSize(width: 852, height: 393))
        try write("landscape-end", at: duration, size: CGSize(width: 852, height: 393))
    }
}
