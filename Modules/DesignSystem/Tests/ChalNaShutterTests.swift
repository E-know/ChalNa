import CoreGraphics
import DesignSystem
import Foundation
import SwiftUI
import Testing
import UIKit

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

    @Test func testBlades_MeetLikeAPinwheel() {
        let size = sizes[0]
        for count in [4, 6] {
            for opening in [CGFloat(0), 0.2, 0.5] {
                let shutter = ChalNaShutter(size: size, opening: opening, blades: count)
                let turn = 2 * CGFloat.pi / CGFloat(count)
                var seen = Set<Int>()
                for point in grid(size, step: 11) {
                    let blade = shutter.blade(at: point)
                    #expect((blade != nil) == shutter.covers(point), "열림 \(opening), \(point)")
                    let dx = point.x - shutter.center.x, dy = point.y - shutter.center.y
                    // 다 닫힌 한가운데는 모든 날개가 겹치는 점이라 뺀다.
                    guard let blade, dx * dx + dy * dy > 16 else { continue }
                    seen.insert(blade)
                    // 가운데를 축으로 날개 한 장만큼 돌린 자리는 다음 날개가 가린다.
                    let turned = CGPoint(
                        x: shutter.center.x + dx * cos(turn) - dy * sin(turn),
                        y: shutter.center.y + dx * sin(turn) + dy * cos(turn)
                    )
                    #expect(shutter.blade(at: turned) == (blade + 1) % count, "날개 \(count), 열림 \(opening), \(point)")
                }
                #expect(seen == Set(0..<count), "날개 \(count), 열림 \(opening)")
            }
        }
    }

    /// 날개 안쪽 모서리는 직선이 아니라 구멍을 감싸는 둥근 선이다.
    @Test func testBlades_InnerEdgeIsCurvedAroundTheHole() {
        let shutter = ChalNaShutter(size: sizes[0], opening: 0.4)
        for index in 0..<shutter.blades {
            let tip = shutter.tip(index), root = shutter.root(index)
            let outward = CGVector(dx: (root.x - tip.x) / shutter.reach, dy: (root.y - tip.y) / shutter.reach)
            // 날개 끝에서 조금만 바깥이면 날개 밑이고, 조금만 안쪽이면 구멍이다.
            #expect(shutter.isUnder(index, CGPoint(x: tip.x + outward.dx, y: tip.y + outward.dy)))
            #expect(!shutter.isUnder(index, CGPoint(x: tip.x - outward.dx, y: tip.y - outward.dy)))
            // 끝에서 옆으로 가면 날개가 가운데 쪽으로 휘어 들어와 구멍을 감싼다.
            // 모서리가 직선이라면 끝과 같은 깊이까지만 가려진다.
            let side: CGFloat = 120
            let depth = side * side / (2 * shutter.edgeRadius)
            #expect(depth > 5)
            for sign in [CGFloat(-1), 1] {
                let along = CGPoint(x: tip.x - outward.dy * side * sign, y: tip.y + outward.dx * side * sign)
                #expect(shutter.isUnder(index, CGPoint(x: along.x - outward.dx * (depth - 1),
                                                      y: along.y - outward.dy * (depth - 1))))
                #expect(!shutter.isUnder(index, CGPoint(x: along.x - outward.dx * (depth + 1),
                                                       y: along.y - outward.dy * (depth + 1))))
            }
        }
    }

    /// 날개는 곧장 밀려 들어오지 않고 돌면서 들어온다. 닫히는 내내 같은 방향으로 돈다.
    @Test func testBlades_TurnWhileClosing() {
        let size = sizes[0]
        var previous = ChalNaShutter(size: size, opening: 1).rotation
        for step in stride(from: 99, through: 0, by: -1) {
            let rotation = ChalNaShutter(size: size, opening: CGFloat(step) / 100).rotation
            #expect(rotation > previous)
            previous = rotation
        }
        let turned = (previous - ChalNaShutter(size: size, opening: 1).rotation) * 180 / .pi
        #expect((40...60).contains(turned), "\(turned)")
    }

    @Test func testFourBlades_OpenAndClosedLikeSix() {
        for size in sizes {
            #expect(!grid(size).contains { ChalNaShutter(size: size, opening: 1, blades: 4).covers($0) })
            #expect(grid(size).allSatisfy { ChalNaShutter(size: size, opening: 0, blades: 4).covers($0) })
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

    /// 움직임을 끊는 값은 다 닫힌 그림이고, 이미 뒤집혀 있다. 첫 움직임이 여기서 멎으므로 프레임이
    /// 밀려도 이 그림이 한 번은 그려진다. 그 뒤로는 뒤집힌 화면만 나온다.
    @Test func testTimeline_FirstHalfEndsShutAndInverted() {
        let flip = ChalNaShutterTimeline.flipProgress
        #expect(flip > 0 && flip < 1)
        #expect(ChalNaShutterTimeline.opening(progress: flip) == 0)
        #expect(ChalNaShutterTimeline.isInverted(progress: flip))
        #expect(ChalNaShutterTimeline.flipTime > ChalNaShutterTimeline.shutStart)
        #expect(ChalNaShutterTimeline.flipTime < ChalNaShutterTimeline.openStart)
        for step in 0...1000 {
            let progress = CGFloat(step) / 1000
            #expect(ChalNaShutterTimeline.isInverted(progress: progress) == (progress >= flip))
        }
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
        #expect(ChalNaShutterTimeline.duration < 1.8)
    }

    // MARK: - 런치 스토리보드

    private static let storyboardURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("ChalNa/Resources/LaunchScreen.storyboard")

    /// 런치 화면은 글자 없는 종이색(`ChalNaColor.bg`)이다. 부팅 화면의 첫 프레임과 같아야 한다.
    /// 기대값을 토큰에서 읽으므로, 토큰만 바꾸고 스토리보드를 두면 여기서 걸린다.
    /// 소스 폴더가 없는 곳(기기에서 돌릴 때)에서는 스토리보드를 읽을 수 없어 건너뛴다.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: storyboardURL.path)))
    func testLaunchStoryboard_IsPlainPaper() throws {
        let xml = try String(contentsOf: Self.storyboardURL, encoding: .utf8)
        let pattern = /backgroundColor" red="([0-9.]+)" green="([0-9.]+)" blue="([0-9.]+)" alpha="1"/
        let colors = xml.matches(of: pattern).map { match in
            [match.1, match.2, match.3].map { Int((Double($0)! * 255).rounded()) }
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #expect(UIColor(ChalNaColor.bg).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        #expect(colors == [[red, green, blue].map { Int(($0 * 255).rounded()) }])
        #expect(!xml.contains("<label"))
        #expect(!xml.contains("<imageView"))
    }
}
