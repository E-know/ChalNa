import CoreGraphics
import DesignSystem
import Foundation
import Testing

/// 부팅 화면 셔터의 날개 배치와 시간표.
struct ChalNaShutterTests {
    private let sizes = [
        CGSize(width: 393, height: 852), CGSize(width: 375, height: 667),
        CGSize(width: 852, height: 393), CGSize(width: 440, height: 956),
    ]

    private func grid(_ size: CGSize, step: CGFloat = 23) -> [CGPoint] {
        var points: [CGPoint] = []
        var y: CGFloat = 0
        while y <= size.height {
            var x: CGFloat = 0
            while x <= size.width {
                points.append(CGPoint(x: x, y: y))
                x += step
            }
            y += step
        }
        return points + [CGPoint(x: size.width, y: size.height), CGPoint(x: size.width, y: 0),
                         CGPoint(x: 0, y: size.height)]
    }

    // MARK: - 날개

    @Test func testFullyOpen_NoBladeIsOnScreen() {
        for size in sizes {
            let shutter = ChalNaShutter(size: size, opening: 1)
            #expect(!grid(size).contains { shutter.covers($0) }, "\(size)")
        }
    }

    @Test func testClosed_BladesCoverTheWholeScreen() {
        for size in sizes {
            let shutter = ChalNaShutter(size: size, opening: 0)
            #expect(grid(size).allSatisfy { shutter.covers($0) }, "\(size)")
        }
    }

    @Test func testHalfOpen_CenterShowsThroughAndCornersAreCovered() {
        for size in sizes {
            let shutter = ChalNaShutter(size: size, opening: 0.3)
            #expect(!shutter.covers(CGPoint(x: size.width / 2, y: size.height / 2)))
            #expect(shutter.covers(.zero))
            #expect(shutter.covers(CGPoint(x: size.width, y: size.height)))
        }
    }

    /// 닫히는 동안 한 번 가려진 자리는 다시 드러나지 않는다. 구멍이 돌면서 줄어도 깜빡이지 않는다.
    @Test func testClosing_NeverUncoversAPoint() {
        let size = sizes[0]
        let points = grid(size, step: 17)
        var covered = Set<Int>()
        for step in stride(from: 200, through: 0, by: -1) {
            let shutter = ChalNaShutter(size: size, opening: CGFloat(step) / 200)
            for (index, point) in points.enumerated() {
                if shutter.covers(point) {
                    covered.insert(index)
                } else {
                    #expect(!covered.contains(index), "열림 \(step)/200, \(point)")
                }
            }
        }
        #expect(covered.count == points.count)
    }

    @Test func testBlades_FourMeetLikeAPinwheel() {
        let size = sizes[0]
        for opening in [CGFloat(0), 0.2, 0.5] {
            let shutter = ChalNaShutter(size: size, opening: opening)
            var seen = Set<Int>()
            for point in grid(size, step: 11) {
                let blade = shutter.blade(at: point)
                #expect((blade != nil) == shutter.covers(point), "열림 \(opening), \(point)")
                guard let blade else { continue }
                seen.insert(blade)
                // 가운데를 축으로 사분의 일 바퀴 돌린 자리는 다음 날개가 가린다.
                let dx = point.x - shutter.center.x, dy = point.y - shutter.center.y
                let turned = CGPoint(x: shutter.center.x - dy, y: shutter.center.y + dx)
                #expect(shutter.blade(at: turned) == (blade + 1) % 4, "열림 \(opening), \(point)")
            }
            #expect(seen == [0, 1, 2, 3], "열림 \(opening)")
        }
    }

    @Test func testOpening_IsClamped() {
        let size = sizes[0]
        #expect(ChalNaShutter(size: size, opening: -1) == ChalNaShutter(size: size, opening: 0))
        #expect(ChalNaShutter(size: size, opening: 2) == ChalNaShutter(size: size, opening: 1))
    }

    // MARK: - 시간표

    @Test func testTimeline_StartsAndEndsWithBladesOffScreen() {
        #expect(ChalNaShutterTimeline.opening(progress: 0) == 1)
        #expect(ChalNaShutterTimeline.opening(progress: 1) == 1)
        #expect(ChalNaShutterTimeline.opening(progress: -1) == 1)
        #expect(ChalNaShutterTimeline.opening(progress: 2) == 1)
    }

    @Test func testTimeline_ClosesOnceThenOpens() {
        var previous: CGFloat = 1
        var reachedShut = false
        for step in 0...2000 {
            let opening = ChalNaShutterTimeline.opening(progress: CGFloat(step) / 2000)
            #expect((0...1).contains(opening))
            if reachedShut {
                #expect(opening >= previous, "닫힌 뒤에는 열리기만 한다: \(step)")
            } else {
                #expect(opening <= previous, "닫히기 전에는 닫히기만 한다: \(step)")
            }
            if opening == 0 { reachedShut = true }
            previous = opening
        }
        #expect(reachedShut)
    }

    /// 화면은 날개가 다 닫혀 있는 사이에만 뒤집힌다. 뒤집히는 순간이 보이면 안 된다.
    @Test func testTimeline_InvertsOnlyWhileShut() {
        #expect(!ChalNaShutterTimeline.isInverted(progress: 0))
        #expect(ChalNaShutterTimeline.isInverted(progress: 1))
        var previous = false
        var flips = 0
        for step in 0...5000 {
            let progress = CGFloat(step) / 5000
            let inverted = ChalNaShutterTimeline.isInverted(progress: progress)
            if inverted != previous {
                flips += 1
                #expect(ChalNaShutterTimeline.opening(progress: progress) == 0)
                #expect(ChalNaShutterTimeline.opening(progress: CGFloat(step - 1) / 5000) == 0)
            }
            previous = inverted
        }
        #expect(flips == 1)
    }

    @Test func testTimeline_TitleIsThereBeforeTheBladesMove() {
        #expect(ChalNaShutterTimeline.titleOpacity(progress: 0) == 0)
        for step in 0...1000 {
            let progress = CGFloat(step) / 1000
            if ChalNaShutterTimeline.opening(progress: progress) < 1 {
                #expect(ChalNaShutterTimeline.titleOpacity(progress: progress) == 1)
            }
        }
        #expect(ChalNaShutterTimeline.titleOpacity(progress: 1) == 1)
    }

    @Test func testTimeline_FadeMixRunsOverTheShutterWindow() {
        #expect(ChalNaShutterTimeline.fadeMix(progress: 0) == 0)
        #expect(ChalNaShutterTimeline.fadeMix(progress: 1) == 1)
        var previous: CGFloat = 0
        for step in 0...1000 {
            let progress = CGFloat(step) / 1000
            let mix = ChalNaShutterTimeline.fadeMix(progress: progress)
            #expect(mix >= previous)
            if ChalNaShutterTimeline.titleOpacity(progress: progress) < 1 { #expect(mix == 0) }
            previous = mix
        }
    }

    @Test func testTimeline_IsShort() {
        #expect(ChalNaShutterTimeline.duration < 1.5)
    }

    // MARK: - 런치 스토리보드

    private static let storyboardURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("ChalNa/Resources/LaunchScreen.storyboard")

    /// 런치 화면은 글자 없는 종이색(#F8F6F0)이다. 부팅 화면의 첫 프레임과 같아야 한다.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: storyboardURL.path)))
    func testLaunchStoryboard_IsPlainPaper() throws {
        let xml = try String(contentsOf: Self.storyboardURL, encoding: .utf8)
        let pattern = /backgroundColor" red="([0-9.]+)" green="([0-9.]+)" blue="([0-9.]+)" alpha="1"/
        let colors = xml.matches(of: pattern).map { match in
            [match.1, match.2, match.3].map { Int((Double($0)! * 255).rounded()) }
        }
        #expect(colors == [[0xF8, 0xF6, 0xF0]])
        #expect(!xml.contains("<label"))
        #expect(!xml.contains("<imageView"))
    }
}
