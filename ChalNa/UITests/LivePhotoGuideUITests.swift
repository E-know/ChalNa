import XCTest

/// 홈의 촬영 안내 줄 → 안내 시트 → 닫기까지의 도달성.
/// devMock 은 사진 권한 없이 홈에 도달하기 위한 것일 뿐 시각 검증 채널이 아니다.
/// 그림의 시간표는 `FilmStillFeatureTests/LivePhotoGuideTests` 가 숫자로 검사한다.
@MainActor
final class LivePhotoGuideUITests: XCTestCase {
    private func launch(language: String = "ko", largeType: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ko)", "-appLanguage", language]
        if largeType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                    "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    private func openGuide(in app: XCUIApplication) {
        let row = app.buttons["home.livePhotoGuide"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), app.debugDescription)
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "홈의 촬영 안내 줄을 누를 수 있어야 한다")
        attach("home-live-photo-guide-row", app)
        row.tap()
        XCTAssertTrue(app.buttons["livePhotoGuide.done"].waitForExistence(timeout: 5), app.debugDescription)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testGuideOpensFromHomeAndClosesWithDone() {
        let app = launch()
        openGuide(in: app)

        let row = app.buttons["home.livePhotoGuide"].firstMatch
        XCTAssertTrue(app.staticTexts["찍는 법"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["livePhotoGuide.buttonIllustration"].exists)
        attach("live-photo-guide-top", app)

        let keyTip = app.descendants(matching: .any)["livePhotoGuide.keyTip"]
        for _ in 0..<4 where !keyTip.isHittable { app.swipeUp() }
        XCTAssertTrue(keyTip.isHittable, "LIVE 표시 요령까지 스크롤로 닿아야 한다")
        XCTAssertTrue(app.descendants(matching: .any)["livePhotoGuide.captureIllustration"].exists)
        attach("live-photo-guide-tips", app)

        let done = app.buttons["livePhotoGuide.done"]
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.isHittable, "닫으면 홈으로 돌아온다")
    }

    func testGuideClosesWithToolbarButton() {
        let app = launch()
        openGuide(in: app)
        let close = app.buttons["livePhotoGuide.close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["livePhotoGuide.done"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["home.newFilm"].isHittable)
    }

    /// 시트 내용의 글자 크기 상한은 프레젠테이션 경계에서 다시 걸어야 한다.
    /// 가장 큰 글자에서도 아래 `확인`이 화면 안에 있고 누를 수 있어야 한다.
    func testGuideStaysUsableAtLargestTextSize() {
        let app = launch(largeType: true)
        openGuide(in: app)
        let done = app.buttons["livePhotoGuide.done"]
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(done.frame))
        attach("live-photo-guide-largest-text", app)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    func testGuideIsLocalizedInEnglishAndJapanese() {
        for (language, title) in [("en", "How to shoot Live Photos"), ("ja", "Live Photosの撮り方")] {
            let app = launch(language: language)
            openGuide(in: app)
            XCTAssertTrue(app.navigationBars[title].exists || app.staticTexts[title].exists,
                          "\(language): \(app.debugDescription)")
            attach("live-photo-guide-\(language)", app)
            app.terminate()
        }
    }
}
