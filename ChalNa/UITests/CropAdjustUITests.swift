import XCTest

/// 크롭 조정 화면 검증 (devMock 픽스처 사용, 사진 권한 불필요).
///
/// - 스모크 테스트가 보증하는 것은 "조정 화면에 도달하고, 드래그·핀치·회전·더블탭 제스처를 실행해도
///   크래시 없이 컨트롤이 계속 살아 있다" 뿐이다. **시각/기하 계약(여백이 검정으로 보이는지,
///   프레이밍이 유지되는지 등)은 검증하지 않는다** — assertion 은 버튼·힌트 텍스트의 존재
///   확인(`waitForExistence`)뿐이고 화면 내용은 보지 않는다.
/// - devMock 픽스처는 실제 미디어(사진 라이브러리)와 너무 달라 시각 검증 채널로 쓰지 않는다
///   (사용자 지시). 실제 시각 검증은 사용자가 실제 사진 라이브러리로 별도 진행한다.
/// - 기하·여백 계약은 유닛 테스트가 담당한다: `CompositionServiceTests/ClipFramingTests`
///   (offset 이 제약 없이 반영되는지, 축소 시 결과 사각형이 캔버스보다 작아지는지)와
///   `CompositionServiceTests/CompositorRenderTests`(실제 export 프레임을 픽셀 샘플링해
///   축소 여백이 검정인지 확인).
/// - **실측 기록**: 이 파일의 이전 버전으로 아래 제스처 시퀀스를 2회 독립 실행한 결과,
///   핀치(`withScale: 0.5`, 손가락을 모으는 축소 방향) 이후의 체크포인트(`40-after-pinch-in`,
///   `50-after-drag-left`)가 그 앞 체크포인트(`30-after-drag-right`)와 스크린샷이 바이트
///   단위로 완전히 동일했다(2회 모두 재현). **이 관찰은 완전히 설명된다.** dev fixture 4개
///   (`Modules/PhotosService/Resources/DevFixtures/*.mp4`)는 전부 `mdls`/
///   `AVAssetTrack.naturalSize` 로 교차 확인한 **360×640 세로(9:16)** 라 1080×1920 캔버스와
///   종횡비가 정확히 일치한다 — `fillScale = max(1080/360, 1920/640) = max(3.0, 3.0) = 3.0`
///   이라 스케일된 전경(1080×1920)이 캔버스와 정확히 같고, 옛 `maxOffsetFraction`(scale 1
///   기준)은 **양축 모두 (0, 0)** 이었다. 즉 어느 방향으로 드래그해도 결과가 달라질 수 없었다.
///   또한 옛 `ClipAdjustView` 는 핀치를 `min(max(scale, 1.0), 4.0)` 로 클램프해
///   `app.pinch(withScale: 0.5)` 가 scale 1.0 으로 커밋됐다. 즉 이 체크포인트들은 **당시
///   코드의 명세된 동작 그 자체**였다 — "XCUITest 합성 제스처가 뷰에 관측 가능한 변화를 못
///   만든다"는 결론은 이 관찰로 뒷받침되지 않으며, 진짜 원인이 밝혀졌으니 이제 그런 결론을 낼
///   필요도 없다. 다음 사람이 같은 조사를 반복하거나 그 잘못된 결론으로 다시 가지 않도록
///   남겨둔다.
///
/// 각 체크포인트에서 `Thread.sleep` 으로 화면을 유지해, 호스트에서 `simctl io screenshot`
/// 폴링으로 프레임을 수집할 수 있게 한다. XCTAttachment 스냅샷도 함께 남긴다.
final class CropAdjustUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAdjustFlow_SurvivesGestureRotationAndReset() throws {
        let app = launchTimeline()
        let adjustButton = app.buttons["timeline.adjust"].firstMatch
        XCTAssertTrue(adjustButton.waitForExistence(timeout: 15), "타임라인 하단 조정 버튼")
        checkpoint(app, name: "10-timeline", holdSeconds: 3)

        // 조정 화면 진입
        adjustButton.tap()
        let hint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '두 손가락으로 크기'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 10), "조정 화면 힌트 텍스트")
        checkpoint(app, name: "20-adjust-initial", holdSeconds: 3)

        // 캔버스 중심 좌표 (화면 중앙 부근이 캔버스 안쪽)
        let canvasCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))

        // 1) 우측으로 크게 드래그한다.
        let farRight = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.45))
        canvasCenter.press(forDuration: 0.2, thenDragTo: farRight,
                           withVelocity: 300, thenHoldForDuration: 1.0)
        XCTAssertTrue(hint.exists, "캔버스 중앙에서 오른쪽으로 드래그하면 조정 화면에 머물러야 한다")
        checkpoint(app, name: "30-after-drag-right", holdSeconds: 3)

        // 2) 핀치 인(손가락을 모으는 축소) 제스처를 실행한다.
        app.pinch(withScale: 0.5, velocity: -1.0)
        checkpoint(app, name: "40-after-pinch-in", holdSeconds: 3)

        // 3) 좌측으로 드래그한다.
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
        canvasCenter.press(forDuration: 0.2, thenDragTo: left,
                           withVelocity: 300, thenHoldForDuration: 1.0)
        checkpoint(app, name: "50-after-drag-left", holdSeconds: 3)

        // 4) 회전 버튼을 탭한다.
        let rotateButton = app.buttons["90° 회전"].firstMatch
        XCTAssertTrue(rotateButton.waitForExistence(timeout: 5), "회전 버튼")
        rotateButton.tap()
        checkpoint(app, name: "55-after-rotate", holdSeconds: 3)
        // 원위치(r0)로 3번 더 회전.
        for _ in 0..<3 { rotateButton.tap() }

        // 5) 더블탭 = 센터 크롭 리셋
        canvasCenter.doubleTap()
        checkpoint(app, name: "60-double-tap-reset", holdSeconds: 3)
        let apply = app.buttons["timeline.adjust.apply"]
        XCTAssertTrue(apply.isHittable)
        apply.tap()
        XCTAssertTrue(adjustButton.waitForExistence(timeout: 5), "조정 적용 후 타임라인 복귀")

        adjustButton.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        let leadingEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.45))
        leadingEdge.press(forDuration: 0.1, thenDragTo: farRight)
        XCTAssertTrue(adjustButton.waitForExistence(timeout: 5), "화면 가장자리에서는 시스템 뒤로가기로 복귀한다")
    }

    /// 실제 UIKit 팬을 거쳐 적용되는 구도와 햅틱 요청 횟수를 확인한다.
    func testCenterAlignmentSnapsAndRequestsOneHapticOnEachAxis() throws {
        let app = launchTimeline(snapProbe: true)
        let adjust = app.buttons["timeline.adjust"].firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 15))
        adjust.tap()

        let probe = app.descendants(matching: .any)["timeline.adjust.snapProbe"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        let initial = try framingState(probe)

        // 클립의 가장자리와 캔버스의 가장자리가 맞지 않는 크기에서 중심 스냅을 검증한다.
        probe.pinch(withScale: 0.6, velocity: -1)
        let resized = try framingState(probe)
        XCTAssertLessThan(resized.scale, initial.scale * 0.85, "실제 핀치로 클립이 축소되어야 한다")

        let center = probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let canvas = probe.frame.size
        // UIKit이 팬을 인식하기 전에 무시하는 이동분을 고려해 목표보다 6pt 더 움직인다.
        let additionalTravel: CGFloat = 6
        for axis in [CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)] {
            let start = try framingState(probe)
            let startOffset = start.offset.dx * axis.dx + start.offset.dy * axis.dy
            let canvasLength = canvas.width * axis.dx + canvas.height * axis.dy
            let edgeOffset = canvasLength * (1 - resized.scale) / 2
            pan(center, along: axis, by: edgeOffset - startOffset + additionalTravel)
            let displaced = try framingState(probe)
            let displacement = displaced.offset.dx * axis.dx + displaced.offset.dy * axis.dy
            XCTAssertGreaterThan(displacement, 35, "스냅 거리 밖에서는 자유롭게 이동해야 한다")
            XCTAssertEqual(displacement, edgeOffset, accuracy: 0.5, "클립과 캔버스의 변이 정확히 맞아야 한다")
            XCTAssertEqual(displaced.feedbackCount, start.feedbackCount + 1, "가장자리에 붙을 때 햅틱을 한 번 요청해야 한다")

            pan(center, along: axis, by: -displacement - additionalTravel)
            let snapped = try framingState(probe)
            let alignedOffset = snapped.offset.dx * axis.dx + snapped.offset.dy * axis.dy
            let otherAxisChange = (snapped.offset.dx - displaced.offset.dx) * axis.dy
                + (snapped.offset.dy - displaced.offset.dy) * axis.dx
            XCTAssertEqual(alignedOffset, 0, accuracy: 0.5, "이동한 축의 중심선에 정확히 붙어야 한다")
            XCTAssertEqual(otherAxisChange, 0, accuracy: 0.5, "다른 축의 위치는 유지되어야 한다")
            XCTAssertEqual(snapped.scale, resized.scale, accuracy: 0.001, "이동으로 크기가 바뀌면 안 된다")
            XCTAssertEqual(snapped.feedbackCount, displaced.feedbackCount + 1, "붙을 때 햅틱을 한 번 요청해야 한다")
        }

        pan(center, along: CGVector(dx: 1, dy: 0), by: 64)
        XCTAssertGreaterThan(try framingState(probe).offset.dx, 35, "붙은 중심에서도 다시 움직일 수 있어야 한다")
    }

    private func launchTimeline(snapProbe: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        if snapProbe { app.launchEnvironment["CHALNA_UI_TEST_FRAMING_SNAP"] = "1" }
        app.launchArguments += ["-AppleLanguages", "(ko)"]
        app.launch()

        let newVlog = app.buttons["home.newFilm"].firstMatch
        XCTAssertTrue(newVlog.waitForExistence(timeout: 10), "홈의 새 필름 버튼")
        newVlog.tap()

        let firstAsset = app.buttons.matching(NSPredicate(format: "label CONTAINS '협재 바다'")).firstMatch
        XCTAssertTrue(firstAsset.waitForExistence(timeout: 10), "dev fixture: 협재 바다")
        firstAsset.tap()
        let secondAsset = app.buttons.matching(NSPredicate(format: "label CONTAINS '카페 테이블'")).firstMatch
        XCTAssertTrue(secondAsset.waitForExistence(timeout: 5), "dev fixture: 카페 테이블")
        secondAsset.tap()

        let confirm = app.buttons["picker.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "편집으로 이동하는 버튼")
        confirm.tap()
        return app
    }

    private func pan(_ start: XCUICoordinate, along axis: CGVector, by distance: CGFloat) {
        let end = start.withOffset(CGVector(dx: axis.dx * distance, dy: axis.dy * distance))
        start.press(forDuration: 0.15, thenDragTo: end, withVelocity: 150, thenHoldForDuration: 0.15)
    }

    private func framingState(_ probe: XCUIElement) throws -> (scale: Double, offset: CGVector, feedbackCount: Int) {
        let reading = try XCTUnwrap(probe.value as? String)
        let fields = reading.split(separator: ",")
        let parts = try XCTUnwrap(fields.count == 4 ? fields : nil, "구도 계측 값: \(reading)")
        let scale = try XCTUnwrap(Double(parts[0]))
        let x = try XCTUnwrap(Double(parts[1]))
        let y = try XCTUnwrap(Double(parts[2]))
        let count = try XCTUnwrap(Int(parts[3]))
        return (scale, CGVector(dx: x, dy: y), count)
    }

    /// XCTAttachment 스냅샷 + 호스트 폴링용 대기.
    private func checkpoint(_ app: XCUIApplication, name: String, holdSeconds: TimeInterval) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        Thread.sleep(forTimeInterval: holdSeconds)
    }
}
