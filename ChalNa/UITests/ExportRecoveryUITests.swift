import XCTest

/// 영상 합성과 앱 내 보관은 실제 구현을 사용한다. 사진 쓰기만 거부로 대체한다.
final class ExportRecoveryUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCancelExitThenKeepOneAppCopyAndDecodeAfterRelaunch() {
        let title = "Recovery-" + UUID().uuidString.prefix(8)
        let app = exportWithoutPhotos(title: title)
        let home = app.buttons["내 필름으로"].firstMatch
        tap(home)
        cancelDiscard(in: app)

        let keep = app.buttons["export.keepAppCopy"].firstMatch
        if !keep.isHittable { app.swipeUp() }
        tap(keep)
        XCTAssertTrue(app.staticTexts["앱에 영상을 저장했어요"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        tap(home)

        let latest = app.buttons.matching(identifier: "home.latestFilm")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 10), "앱에 보관한 뒤에는 삭제 확인 없이 홈으로 돌아와야 합니다.")
        app.terminate()
        app.launch()
        tap(latest)
        tap(app.buttons["완성된 영상 재생"].firstMatch)
        let close = app.buttons["닫기"].firstMatch
        tap(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        // 재생 화면이 열리는 것 외에 임시 파일이 정리된 뒤 실제 영상 프레임을 읽을 수 있는지도 확인한다.
        let still = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(still.waitForExistence(timeout: 10))
        if !still.isHittable { app.swipeUp() }
        tap(still)
        let share = app.buttons["filmStill.share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 15), "앱 사본에서 JPEG를 만들 수 있어야 합니다.")
        tap(app.buttons["filmStill.close"].firstMatch)
    }

    func testCancelCloseThenConfirmDiscardToStartAnotherFilm() {
        let title = "Discard-" + UUID().uuidString.prefix(8)
        let app = exportWithoutPhotos(title: title)
        tap(app.navigationBars.buttons["닫기"].firstMatch)
        cancelDiscard(in: app)

        let home = app.buttons["내 필름으로"].firstMatch
        XCTAssertTrue(home.wait(for: \.isHittable, toEqual: true, timeout: 5))
        home.press(forDuration: 1)
        tap(app.buttons["다른 영상 만들기"].firstMatch)
        tap(discardAction(in: app, id: "export.confirmDiscard", title: "저장하지 않고 나가기"))

        let picker = app.textFields["picker.title"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse((picker.value as? String)?.contains(title) == true)
        XCTAssertFalse(app.buttons["export.keepAppCopy"].exists)
    }

    private func exportWithoutPhotos(title: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchEnvironment["CHALNA_UI_TEST_DENY_VIDEO_SAVE"] = "1"
        app.launchArguments += [
            "-AppleLanguages", "(ko)", "-appLanguage", "ko",
            "-filmStorageMode", "photosOnly", "-filmOutputResolution", "hd"
        ]
        app.launch()
        tap(app.buttons["home.newFilm"].firstMatch)
        let name = app.textFields["picker.title"].firstMatch
        tap(name)
        name.typeText(title + "\n")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "협재 바다")).firstMatch)
        tap(app.buttons["picker.confirm"].firstMatch)
        tap(app.buttons["timeline.export"].firstMatch)
        tap(app.buttons["필름 만들기"].firstMatch)
        XCTAssertTrue(app.buttons["export.keepAppCopy"].firstMatch.waitForExistence(timeout: 120), app.debugDescription)
        XCTAssertTrue(app.staticTexts["사진 추가 권한이 필요해요"].firstMatch.exists)
        return app
    }

    private func cancelDiscard(in app: XCUIApplication) {
        tap(discardAction(in: app, id: "export.cancelDiscard", title: "취소"))
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["export.keepAppCopy"].firstMatch.waitForExistence(timeout: 5))
    }

    private func discardAction(in app: XCUIApplication, id: String, title: String) -> XCUIElement {
        // 시스템 알림에서 SwiftUI 버튼 식별자를 노출하지 않는 iOS 버전도 지원한다.
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 8), app.debugDescription)
        return alert.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", id, title)).firstMatch
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 10), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        element.tap()
    }
}
