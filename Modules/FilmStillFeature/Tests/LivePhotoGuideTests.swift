import Testing
@testable import FilmStillFeature

/// 촬영 안내의 카메라 화면 종류와 ‘잘 찍는 법’ 그림의 시간표.
struct LivePhotoGuideTests {
    private typealias Loop = LivePhotoGuide.CaptureLoop

    // MARK: - 카메라 화면 종류

    @Test(arguments: [26, 27, 30])
    func indicatorsFromIOS26(major: Int) {
        let style = LivePhotoGuide.CameraStyle(majorVersion: major)
        #expect(style == .indicators)
        #expect(style.explainsHiddenButton, "버튼이 화면에 없을 수 있으므로 찾는 방법을 덧붙인다")
    }

    @Test(arguments: [17, 18])
    func topBarBeforeIOS26(major: Int) {
        let style = LivePhotoGuide.CameraStyle(majorVersion: major)
        #expect(style == .topBar)
        #expect(!style.explainsHiddenButton, "버튼이 항상 보이는 화면에는 덧붙이지 않는다")
    }

    // MARK: - 시간표

    @Test func loopMatchesRealLivePhotoTiming() {
        #expect(Loop.lead == 1.5)
        #expect(Loop.tail == 1.5)
        #expect(Loop.period == Loop.lead + Loop.tail + Loop.rest)
        #expect(Loop.rest > 0, "표시가 사라진 모습을 볼 시간이 있어야 한다")
    }

    @Test func beforeShutter_NoBadge() {
        let start = Loop.moment(at: 0)
        #expect(start.progress == 0)
        #expect(!start.isRecordingTail)
        #expect(!start.shutterPressed)

        let justBefore = Loop.moment(at: Loop.lead - 0.01)
        #expect(!justBefore.isRecordingTail)
        #expect(!justBefore.shutterPressed)
        #expect(justBefore.progress < 0.5)
    }

    @Test func atShutter_BadgeAppearsAndButtonIsPressed() {
        let shutter = Loop.moment(at: Loop.lead)
        #expect(shutter.progress == 0.5, "셔터는 3초의 한가운데다")
        #expect(shutter.isRecordingTail)
        #expect(shutter.shutterPressed)

        let afterPress = Loop.moment(at: Loop.lead + Loop.pressDuration + 0.01)
        #expect(afterPress.isRecordingTail, "버튼에서 손을 떼도 표시는 남는다")
        #expect(!afterPress.shutterPressed)
    }

    @Test func badgeStaysForWholeTail_ThenDisappears() {
        let lastMoment = Loop.moment(at: Loop.lead + Loop.tail - 0.01)
        #expect(lastMoment.isRecordingTail)
        #expect(lastMoment.progress < 1)

        let end = Loop.moment(at: Loop.lead + Loop.tail)
        #expect(!end.isRecordingTail)
        #expect(end.progress == 1)
    }

    @Test func rest_KeepsProgressAtEndWithoutBadge() {
        let resting = Loop.moment(at: Loop.lead + Loop.tail + Loop.rest / 2)
        #expect(resting.progress == 1)
        #expect(!resting.isRecordingTail)
        #expect(!resting.shutterPressed)
    }

    @Test func progressNeverLeavesUnitRange() {
        var time = -2 * Loop.period
        while time <= 3 * Loop.period {
            let progress = Loop.moment(at: time).progress
            #expect(progress >= 0 && progress <= 1, "t=\(time)")
            time += 0.05
        }
    }

    @Test func timeWrapsIntoOnePeriod() {
        let inside = Loop.moment(at: 2)
        #expect(Loop.moment(at: 2 + Loop.period).isRecordingTail == inside.isRecordingTail)
        #expect(abs(Loop.moment(at: 2 + 3 * Loop.period).progress - inside.progress) < 1e-9)
        #expect(abs(Loop.moment(at: 2 - Loop.period).progress - inside.progress) < 1e-9)
        #expect(Loop.moment(at: 2 - Loop.period).isRecordingTail == inside.isRecordingTail)
    }

    @Test func nonFiniteTimeFallsBackToStart() {
        #expect(Loop.moment(at: .nan) == Loop.moment(at: 0))
        #expect(Loop.moment(at: .infinity) == Loop.moment(at: 0))
    }

    /// 동작 줄이기에서는 그림이 멈춘다. 멈춘 그림이 이 안내의 핵심(표시가 떠 있는 동안 녹화 중)을 보여야 한다.
    @Test func reduceMotionFrameShowsBadge() {
        let still = Loop.moment(at: Loop.stillTime)
        #expect(still.isRecordingTail)
        #expect(!still.shutterPressed)
        #expect(still.progress > 0.5 && still.progress < 1)
    }
}
