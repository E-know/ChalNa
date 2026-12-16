import XCTest

/// 부팅 화면 ‘셔터’. 날개가 다시 열린 뒤 이름이 앱 언어의 이름으로 바뀌는지, 그 뒤 홈에 닿는지 확인한다.
final class SplashUITests: XCTestCase {
    func testKorean_NameStaysChalNaInHangul() {
        continueAfterFailure = false
        let app = launch(system: "ko", app: "ko")
        XCTAssertEqual(settledTitle(in: app, expected: "찰나"), "찰나")
        reachHome(in: app)
    }

    func testEnglish_NameBecomesTheEnglishAppName() {
        continueAfterFailure = false
        let app = launch(system: "en", app: "en")
        XCTAssertEqual(settledTitle(in: app, expected: "ChalNa"), "ChalNa")
        reachHome(in: app)
    }

    /// 기기는 한국어인데 앱 언어만 영어로 바꾼 경우. 이름은 기기 언어가 아니라 앱 언어를 따른다.
    func testAppLanguageEnglishOnKoreanDevice_NameFollowsTheAppLanguage() {
        continueAfterFailure = false
        let app = launch(system: "ko", app: "en")
        XCTAssertEqual(settledTitle(in: app, expected: "ChalNa"), "ChalNa")
    }

    func testAppLanguageKoreanOnEnglishDevice_NameFollowsTheAppLanguage() {
        continueAfterFailure = false
        let app = launch(system: "en", app: "ko")
        XCTAssertEqual(settledTitle(in: app, expected: "찰나"), "찰나")
    }

    /// 일본어의 이름은 일본 App Store 의 이름 ‘ひととき’다.
    func testAppLanguageJapaneseOnKoreanDevice_NameIsTheJapaneseAppName() {
        continueAfterFailure = false
        let app = launch(system: "ko", app: "ja")
        XCTAssertEqual(settledTitle(in: app, expected: "ひととき"), "ひととき")
        reachHome(in: app)
    }

    /// 앱 언어를 고른 적이 없으면(처음 실행) 기기 언어를 따른다.
    func testNoAppLanguageChosen_NameFollowsTheDeviceLanguage() {
        continueAfterFailure = false
        let app = launch(system: "ja", app: "system")
        XCTAssertEqual(settledTitle(in: app, expected: "ひととき"), "ひととき")
    }

    func testNoAppLanguageChosenOnEnglishDevice_NameIsEnglish() {
        continueAfterFailure = false
        let app = launch(system: "en", app: "system")
        XCTAssertEqual(settledTitle(in: app, expected: "ChalNa"), "ChalNa")
    }

    /// - Parameters:
    ///   - system: 기기 언어.
    ///   - app: 앱에서 고른 언어. `system` 은 고른 적이 없는 처음 상태와 같다.
    private func launch(system: String, app language: String) -> XCUIApplication {
        let locales = ["ko": "ko_KR", "en": "en_US", "ja": "ja_JP"]
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        // 이름을 읽을 동안 부팅 화면을 붙잡아 둔다. 테스트 러너가 앱이 한가해지기를 기다리는 데만 3~4초를 쓴다.
        app.launchEnvironment["CHALNA_SPLASH_HOLD"] = "12"
        app.launchArguments = [
            "-AppleLanguages", "(\(system))", "-AppleLocale", locales[system] ?? "ko_KR", "-appLanguage", language,
        ]
        app.launch()
        return app
    }

    /// 셔터가 끝난 뒤의 이름. 닫히기 전에는 어느 언어에서나 ‘찰나’이므로 기대한 이름이 될 때까지 기다린다.
    private func settledTitle(
        in app: XCUIApplication, expected: String, file: StaticString = #filePath, line: UInt = #line
    ) -> String {
        let title = app.staticTexts["splash.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        // 셔터가 닫혔다 열리는 데 1.3초쯤 걸린다.
        Thread.sleep(forTimeInterval: 2)
        let deadline = Date().addingTimeInterval(4)
        while title.exists, title.label != expected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        return title.exists ? title.label : ""
    }

    private func reachHome(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["splash.title"].waitForNonExistence(timeout: 20),
                      "부팅 화면이 걷혀야 한다", file: file, line: line)
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
    }
}
