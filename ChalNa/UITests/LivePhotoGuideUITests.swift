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

    private func guideRow(in app: XCUIApplication) -> XCUIElement {
        app.buttons["home.livePhotoGuide"].firstMatch
    }

    /// 홈이 그려질 때까지 기다린다. 필름이 많으면 안내 줄은 목록 맨 아래에 있어, 가까이 스크롤하기 전에는 없다.
    private func waitForHome(_ app: XCUIApplication) {
        let row = guideRow(in: app)
        let latest = app.buttons["home.latestFilm"].firstMatch
        let deadline = Date().addingTimeInterval(12)
        while !(row.exists || latest.exists), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(row.exists || latest.exists, app.debugDescription)
    }

    private func isReachable(_ row: XCUIElement) -> Bool { row.exists && row.isHittable }

    private func openGuide(in app: XCUIApplication) {
        waitForHome(app)
        let row = guideRow(in: app)
        for _ in 0..<10 where !isReachable(row) { app.swipeUp() }
        XCTAssertTrue(isReachable(row), "홈의 촬영 안내 줄을 누를 수 있어야 한다")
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

        let row = guideRow(in: app)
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
        XCTAssertTrue(isReachable(row), "닫으면 홈의 보던 자리로 돌아온다")
    }

    /// 필름이 화면보다 길게 쌓인 보관함에서, 목록 끝의 안내 줄은 안내를 닫은 뒤에도 그 자리에 있어야 한다.
    /// 목록 높이가 어림값으로 남으면 안내 줄이 마지막 필름 자리에 놓였다가 닫을 때 화면 밖으로 밀려난다(필름 12편에서 실측).
    /// 보관함이 짧은 기기에서는 건너뛴다.
    func testGuideRowStaysPutAfterClosingGuideInLongLibrary() throws {
        let app = launch()
        waitForHome(app)
        let row = guideRow(in: app)
        try XCTSkipIf(isReachable(row), "안내 줄이 스크롤 없이 보이는 보관함에서는 확인할 것이 없습니다.")
        openGuide(in: app)
        let done = app.buttons["livePhotoGuide.done"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        attach("home-after-closing-guide", app)
        XCTAssertTrue(isReachable(row), "안내를 닫아도 안내 줄은 보던 자리에 있어야 한다")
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
