import Foundation
import Testing
@testable import FilmStillFeature

/// 촬영 안내의 카메라 화면 종류와 연습용 셔터.
struct LivePhotoGuideTests {
    private typealias Practice = LivePhotoGuide.CapturePractice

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

    // MARK: - 셔터 연습

    @Test func waitsForPressAndTracksOnlyTheFollowingSecondAndAHalf() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        var practice = Practice.ready
        #expect(!practice.isRecording)
        #expect(practice.progress(at: start.addingTimeInterval(20)) == 0)

        practice.press(at: start)
        #expect(practice.isRecording)
        #expect(Practice.duration == 1.5)
        #expect(practice.progress(at: start) == 0)
        #expect(practice.progress(at: start.addingTimeInterval(0.75)) == 0.5)
        #expect(practice.progress(at: start.addingTimeInterval(1.5)) == 1)
        #expect(practice.progress(at: start.addingTimeInterval(2)) == 1)
    }

    @Test func repeatedTapDoesNotRestartRecording() {
        let start = Date.now
        var practice = Practice.ready
        practice.press(at: start)
        practice.press(at: start.addingTimeInterval(0.5))
        #expect(practice == .recording(since: start))
    }

    @Test func finishedPracticeStaysCompleteUntilNextPress() {
        let next = Date.now
        var practice = Practice.finished
        #expect(!practice.isRecording)
        #expect(practice.progress(at: next) == 1)
        practice.press(at: next)
        #expect(practice.isRecording)
        #expect(practice.progress(at: next) == 0)
    }
}
