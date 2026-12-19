import XCTest

/// 홈 오른쪽 위의 촬영 팁 버튼 → 안내 화면(스택에 올림) → 뒤로 가기까지의 도달성.
/// devMock 은 사진 권한 없이 홈에 도달하기 위한 것일 뿐 시각 검증 채널이 아니다.
/// 셔터의 진행 시간은 `FilmStillFeatureTests/LivePhotoGuideTests` 가 숫자로 검사한다.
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

    private func tipButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["home.livePhotoGuide"].firstMatch
    }

    private func illustration(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["livePhotoGuide.buttonIllustration"]
    }

    /// 안내 화면에서는 내비게이션 바의 첫 버튼이 시스템 뒤로 가기다.
    private func backButton(in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.buttons.firstMatch
    }

    private func openGuide(in app: XCUIApplication) {
        let tip = tipButton(in: app)
        XCTAssertTrue(tip.waitForExistence(timeout: 12), app.debugDescription)
        // iOS 18에서는 부팅 화면 뒤의 전구도 탭 가능한 것으로 보고된다.
        XCTAssertTrue(app.staticTexts["splash.title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(tip.isHittable, "홈 오른쪽 위의 촬영 팁 버튼을 누를 수 있어야 한다")
        attach("home-live-photo-tip-button", app)
        tip.tap()
        XCTAssertTrue(illustration(in: app).waitForExistence(timeout: 5), app.debugDescription)
    }

    private func revealPractice(in app: XCUIApplication) {
        let shutter = app.buttons["livePhotoGuide.shutter"]
        for _ in 0..<4 where !shutter.isHittable { app.swipeUp() }
        XCTAssertTrue(shutter.isHittable)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testGuidePushesFromHomeTipButtonAndGoesBack() {
        let app = launch()
        openGuide(in: app)

        XCTAssertTrue(app.staticTexts["찍는 법"].exists)
        XCTAssertFalse(tipButton(in: app).exists, "안내 화면은 시트가 아니라 홈 위에 올라온다")
        attach("live-photo-guide-top", app)

        let keyTip = app.descendants(matching: .any)["livePhotoGuide.keyTip"]
        for _ in 0..<4 where !keyTip.isHittable { app.swipeUp() }
        XCTAssertTrue(keyTip.isHittable, "LIVE 표시 요령까지 스크롤로 닿아야 한다")
        XCTAssertTrue(app.buttons["livePhotoGuide.shutter"].isHittable)
        attach("live-photo-guide-tips", app)

        let back = backButton(in: app)
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(tipButton(in: app).waitForExistence(timeout: 5), "뒤로 가면 홈으로 돌아온다")
        XCTAssertTrue(app.buttons["home.newFilm"].isHittable)
    }

    func testPracticeWaitsForTapThenFinishesAndCanRepeat() {
        let app = launch()
        openGuide(in: app)
        let shutter = app.buttons["livePhotoGuide.shutter"]
        let live = app.staticTexts["livePhotoGuide.live"]
        revealPractice(in: app)
        XCTAssertEqual(shutter.value as? String, "가운데 셔터를 눌러 보세요")
        XCTAssertFalse(live.exists)

        for _ in 0..<2 {
            shutter.tap()
            XCTAssertTrue(live.waitForExistence(timeout: 0.4))
            XCTAssertFalse(shutter.isEnabled)
            attach("live-photo-guide-hold", app)
            XCTAssertTrue(live.waitForNonExistence(timeout: 3))
            XCTAssertTrue(shutter.isEnabled)
            XCTAssertEqual(shutter.value as? String, "이제 카메라를 내려도 돼요")
        }
        attach("live-photo-guide-finished", app)
    }

    /// 스택에 올린 화면은 루트의 글자 크기 상한을 물려받는다.
    /// 가장 큰 글자에서도 뒤로 가기와 첫 그림이 화면 안에 있어야 한다.
    func testGuideStaysUsableAtLargestTextSize() {
        let app = launch(largeType: true)
        openGuide(in: app)
        let back = backButton(in: app)
        XCTAssertTrue(back.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(back.frame))
        XCTAssertTrue(illustration(in: app).isHittable)
        attach("live-photo-guide-largest-text", app)
        revealPractice(in: app)
        attach("live-photo-practice-largest-text", app)
        back.tap()
        XCTAssertTrue(tipButton(in: app).waitForExistence(timeout: 5))
    }

    func testGuideIsLocalizedInEnglishAndJapanese() {
        for (language, title) in [("en", "How to shoot Live Photos"), ("ja", "Live Photosの撮り方")] {
            let app = launch(language: language)
            openGuide(in: app)
            XCTAssertTrue(app.navigationBars[title].exists || app.staticTexts[title].exists,
                          "\(language): \(app.debugDescription)")
            attach("live-photo-guide-\(language)", app)
            revealPractice(in: app)
            attach("live-photo-practice-\(language)", app)
            app.terminate()
        }
    }
}
