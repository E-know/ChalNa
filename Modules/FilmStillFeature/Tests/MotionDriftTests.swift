import CoreGraphics
import Foundation
import Testing
@testable import FilmStillFeature

/// 움직임이 없는 칸의 확대 반복. 정지 인화와 같은 첫 프레임, 튀지 않는 이음매, 빈 가장자리 없음을 확인한다.
struct MotionDriftTests {
    @Test func startsAtTheStillPeaksMidwayAndReturns() {
        #expect(MotionDrift.scale(frame: 0, period: 90) == 1)
        #expect(MotionDrift.scale(frame: 90, period: 90) == 1)
        #expect(abs(MotionDrift.scale(frame: 45, period: 90) - (1 + MotionDrift.amplitude)) < 1e-12)
        for frame in 0..<90 {
            let scale = MotionDrift.scale(frame: frame, period: 90)
            #expect(scale >= 1 && scale <= 1 + MotionDrift.amplitude + 1e-12)
            #expect(abs(scale - MotionDrift.scale(frame: frame + 90, period: 90)) < 1e-12)
            #expect(abs(scale - MotionDrift.scale(frame: 90 - frame, period: 90)) < 1e-12)
        }
    }

    @Test func theLoopSeamIsAsSmoothAsAnyOtherStep() {
        let period = 78
        let steps = (1...period).map {
            abs(MotionDrift.scale(frame: $0, period: period) - MotionDrift.scale(frame: $0 - 1, period: period))
        }
        // 주기 끝(마지막 → 0번)이 가장 느린 구간 중 하나다.
        #expect(steps[period - 1] <= steps.min()! + 1e-12)
        #expect(steps.max()! < 0.003)
    }

    @Test func zoomStaysInsideTheVisiblePartOfTheCell() {
        let visible = CGRect(x: 40, y: 120, width: 300, height: 400)
        for slot in 0..<4 {
            let drift = MotionDrift(visible: visible, slot: slot, period: 90)
            #expect(visible.contains(drift.anchor))
            #expect(drift.transform(frame: 0).isIdentity)
            let transform = drift.transform(frame: 45)
            let fixed = drift.anchor.applying(transform)
            #expect(abs(fixed.x - drift.anchor.x) < 1e-9 && abs(fixed.y - drift.anchor.y) < 1e-9)
            // 칸에 보이는 모든 점은 보이는 영역 안의 원본을 읽는다.
            let source = visible.applying(transform.inverted())
            #expect(visible.insetBy(dx: -1e-9, dy: -1e-9).contains(source))
        }
    }

    @Test func cellsOfOnePageZoomTowardDifferentPoints() {
        let visible = CGRect(x: 0, y: 0, width: 100, height: 100)
        let anchors = (0..<3).map { MotionDrift(visible: visible, slot: $0, period: 90).anchor }
        #expect(Set(anchors.map { "\($0.x),\($0.y)" }).count == 3)
        #expect(anchors[0] == CGPoint(x: 50, y: 50))
    }
}
