import Photos
import XCTest

/// devMock으로 필름을 실제로 만들어 홈 라이브러리 표지와 생성 한도를 검증한다.
final class HomeLibraryCoverUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testExportedFilmAppearsInHomeLibraryAndDailyLimitBlocksBothEntryPoints() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "photosOnly"]
        app.launch()

        let filmTitle = "필름 " + UUID().uuidString.prefix(8)
        let goHome = createFilm(in: app, title: filmTitle)
        goHome.tap()

        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10), "홈 라이브러리 필름 포스터. \(app.debugDescription)")
        XCTAssertTrue(poster.label.contains(filmTitle), "방금 만든 필름이 최신 표지여야 한다")
        XCTAssertTrue(poster.label.contains("00:04"), "2.4초와 2.0초 클립의 합계")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "home-library-cover"
        attachment.lifetime = .keepAlways
        add(attachment)

        let secondGoHome = createFilm(in: app, title: filmTitle + " 2")
        secondGoHome.press(forDuration: 1)
        let startAnother = app.buttons["다른 영상 만들기"].firstMatch
        XCTAssertTrue(startAnother.waitForExistence(timeout: 5))
        startAnother.tap()
        assertDailyLimit(in: app)
        XCTAssertTrue(secondGoHome.isHittable, "한도에 도달하면 완료 화면에 남아 있어야 한다")

        secondGoHome.tap()
        let newVlog = app.buttons["home.newFilm"].firstMatch
        XCTAssertTrue(newVlog.waitForExistence(timeout: 10))
        newVlog.tap()
        assertDailyLimit(in: app)
        XCTAssertTrue(newVlog.isHittable, "한도에 도달하면 홈에 남아 있어야 한다")
    }

    func testStillFromCompletedFilmAndLibrary() throws {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let title = "한 장 " + UUID().uuidString.prefix(8)
        let home = createFilm(in: app, title: title, keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let share = app.buttons["filmStill.share"].firstMatch
        let save = app.buttons["filmStill.save"].firstMatch
        let feed = app.buttons["filmStill.feed"].firstMatch
        let close = app.buttons["filmStill.close"].firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["1080 × 1920"].waitForExistence(timeout: 5))
        feed.tap()
        XCTAssertTrue(app.staticTexts["1080 × 1350"].waitForExistence(timeout: 5))
        let scrubber = app.descendants(matching: .any)["filmStill.timeline"].firstMatch
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5))
        let initial = scrubber.value as? String
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.8)).tap()
        XCTAssertNotEqual(scrubber.value as? String, initial)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(save.isEnabled && save.isHittable)
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].waitForExistence(timeout: 12))
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(share.isEnabled)
        close.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10))
        XCTAssertTrue(poster.label.contains(title))
        poster.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        XCTAssertTrue(feed.waitForExistence(timeout: 10))
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(save.isEnabled)
        close.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
    }

    func testFilmColorAppliesOnlyOnConfirmationAndSurvivesRatioChanges() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos",
                                "-filmOutputResolution", "hd"]
        app.launch()
        _ = createFilm(in: app, title: "겨울 노을", keepAppCopy: true, feed: true, checkColor: true)
        let play = app.buttons["완성된 영상 재생"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.frame.width / play.frame.height, 0.8, accuracy: 0.015)
    }

    private func checkFilmColor(in app: XCUIApplication) {
        let color = app.buttons["export.color"].firstMatch
        XCTAssertTrue(color.waitForExistence(timeout: 8))
        XCTAssertTrue(color.label.contains("원본"))
        color.tap()
        let warm = app.buttons["videoColor.print.sunset"].firstMatch
        XCTAssertTrue(warm.waitForExistence(timeout: 8))
        warm.tap()
        let slider = app.sliders["videoColor.intensity"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let initial = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0.35)
        let chosen = slider.value as? String
        XCTAssertNotNil(chosen)
        XCTAssertNotEqual(initial, chosen)
        let apply = app.buttons["videoColor.apply"].firstMatch
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        apply.tap()
        XCTAssertTrue(color.waitForExistence(timeout: 8))
        XCTAssertTrue(color.label.contains("노을"))
        color.tap()
        XCTAssertTrue(warm.waitForExistence(timeout: 8))
        XCTAssertTrue(warm.isSelected)
        XCTAssertEqual(slider.value as? String, chosen)
        app.buttons["videoColor.print.silver"].firstMatch.tap()
        app.buttons["videoColor.cancel"].firstMatch.tap()
        XCTAssertTrue(color.waitForExistence(timeout: 8))
        XCTAssertTrue(color.label.contains("노을"))
    }

    func testFeedFilmKeepsTheChosenRatioInTheLibraryAndSupportsStillPhotos() throws {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos",
                                "-filmOutputResolution", "hd"]
        app.launch()
        #if targetEnvironment(simulator)
        let canInspect = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        let previous = canInspect ? videoAssetIDs() : []
        #endif

        let home = createFilm(in: app, title: "피드용 영상", keepAppCopy: true, feed: true)
        let play = app.buttons["완성된 영상 재생"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.frame.width / play.frame.height, 0.8, accuracy: 0.015)
        #if targetEnvironment(simulator)
        if canInspect {
            let added = videoAssetIDs().subtracting(previous)
            XCTAssertEqual(added.count, 1)
            let asset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: Array(added), options: nil).firstObject)
            XCTAssertEqual(asset.pixelWidth, 720)
            XCTAssertEqual(asset.pixelHeight, 900)
        }
        #endif
        home.tap()
        let latest = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        latest.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.frame.width / play.frame.height, 0.8, accuracy: 0.015)
        play.tap()
        let close = app.buttons["닫기"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        close.tap()
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        let share = app.buttons["filmStill.share"].firstMatch
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        app.buttons["filmStill.strip"].firstMatch.tap()
        XCTAssertTrue(app.buttons["filmStill.cell.1"].waitForExistence(timeout: 8))
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        app.buttons["filmStill.close"].firstMatch.tap()
    }

    func testBookmarkReopensWithoutApplyingAndNeverRestoresAPrivateTitle() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchEnvironment["CHALNA_UI_TEST_STYLE_ID"] = UUID().uuidString
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let original = "Summer-42"
        _ = createFilm(in: app, title: original, keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        let styles = app.buttons["filmStill.style"].firstMatch
        let story = app.buttons["filmStill.story"].firstMatch
        let feed = app.buttons["filmStill.feed"].firstMatch
        let cover = app.buttons["filmStill.cover"].firstMatch
        let ink = app.buttons["filmStill.cover.ink"].firstMatch
        let title = app.textFields["filmStill.coverTitle"].firstMatch
        let sheetAction = app.buttons["style.apply"].firstMatch
        let addStyle = app.buttons["style.save"].firstMatch

        func tap(_ button: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(button.waitForExistence(timeout: 10), line: line)
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6), line: line)
            button.tap()
        }

        tap(entry)
        tap(feed)
        tap(cover)
        tap(ink)
        tap(app.buttons["filmStill.clearTitle"].firstMatch)
        title.typeText("private\n")
        tap(styles)
        tap(addStyle)
        XCTAssertTrue(addStyle.waitForNonExistence(timeout: 6))
        app.terminate()
        app.launch()
        tap(app.buttons["home.latestFilm"].firstMatch)
        if entry.waitForExistence(timeout: 8) && !entry.isHittable { app.swipeUp() }
        tap(entry)
        XCTAssertTrue(story.waitForExistence(timeout: 8))
        XCTAssertTrue(story.isSelected)
        tap(styles)
        tap(sheetAction)
        XCTAssertTrue(sheetAction.waitForNonExistence(timeout: 6))
        XCTAssertTrue(feed.isSelected)
        tap(cover)
        XCTAssertTrue(ink.isSelected)
        XCTAssertEqual(title.value as? String, original)
        tap(story)
        tap(styles)
        tap(app.buttons["style.replace"].firstMatch)
        tap(app.alerts.buttons.matching(NSPredicate(format: "label == %@", "교체")).firstMatch)
        XCTAssertTrue(sheetAction.waitForNonExistence(timeout: 6))
        tap(styles)
        XCTAssertTrue(sheetAction.waitForExistence(timeout: 6))
        XCTAssertFalse(sheetAction.isEnabled)
        tap(app.buttons["style.remove"].firstMatch)
        tap(app.alerts.buttons.matching(NSPredicate(format: "label == %@", "삭제")).firstMatch)
        XCTAssertTrue(sheetAction.waitForNonExistence(timeout: 6))
        XCTAssertTrue(story.isSelected)
        XCTAssertEqual(title.value as? String, original)
        tap(styles)
        XCTAssertTrue(addStyle.waitForExistence(timeout: 6))
    }

    func testCoverUsesTheFilmTitleButEditsDoNotRenameTheFilm() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let original = "Island-42"
        let home = createFilm(in: app, title: original, keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        let cover = app.buttons["filmStill.cover"].firstMatch
        let white = app.buttons["filmStill.cover.white"].firstMatch
        let field = app.textFields["filmStill.coverTitle"].firstMatch
        let close = app.buttons["filmStill.close"].firstMatch

        func openCover() {
            XCTAssertTrue(entry.waitForExistence(timeout: 10))
            if !entry.isHittable { app.swipeUp() }
            entry.tap()
            XCTAssertTrue(cover.waitForExistence(timeout: 10))
            cover.tap()
            XCTAssertTrue(white.waitForExistence(timeout: 5))
            XCTAssertFalse(field.exists)
            white.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, original)
        }

        openCover()
        app.buttons["filmStill.clearTitle"].firstMatch.tap()
        field.typeText("Jeju, summer\n")
        XCTAssertEqual(field.value as? String, "Jeju, summer")
        app.buttons["filmStill.cover.ink"].firstMatch.tap()
        app.buttons["filmStill.strip"].firstMatch.tap()
        app.buttons["filmStill.scene"].firstMatch.tap()
        XCTAssertTrue(app.buttons["filmStill.cell.0"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["filmStill.paper.white"].exists)
        cover.tap()
        XCTAssertEqual(field.value as? String, "Jeju, summer")
        let none = app.buttons["filmStill.cover.none"].firstMatch
        none.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        white.tap()
        XCTAssertEqual(field.value as? String, "Jeju, summer")
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].waitForExistence(timeout: 12))
        close.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        home.tap()
        let latest = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 10))
        XCTAssertTrue(latest.label.contains(original))
        latest.tap()
        openCover()
        close.tap()
    }

    func testThreeSeparatePhotosKeepOrderAndAreSavedTogether() throws {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        _ = createFilm(in: app, title: "세 장의 여행", keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()

        let series = app.buttons["filmStill.series"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        let feed = app.buttons["filmStill.feed"].firstMatch
        feed.tap()
        let middle = app.buttons["filmStill.slot.1"].firstMatch
        XCTAssertTrue(middle.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        middle.tap()
        XCTAssertTrue(middle.isSelected)
        let timeline = app.descendants(matching: .any)["filmStill.timeline"].firstMatch
        let oldTime = timeline.value as? String
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.76)).tap()
        let newTime = timeline.value as? String
        XCTAssertNotEqual(oldTime, newTime)
        app.buttons["filmStill.strip"].firstMatch.tap()
        XCTAssertTrue(app.buttons["filmStill.cell.1"].firstMatch.isSelected)
        XCTAssertEqual(timeline.value as? String, newTime)
        series.tap()
        XCTAssertTrue(middle.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        XCTAssertTrue(middle.isSelected)
        XCTAssertFalse(app.buttons["filmStill.paper.white"].exists)

        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        if !save.isHittable { app.swipeUp() }
        #if targetEnvironment(simulator)
        let before = numberedAssets()
        #endif
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].waitForExistence(timeout: 15))
        let third = app.buttons["filmStill.slot.2"].firstMatch
        third.tap()
        XCTAssertTrue(third.isSelected)
        XCTAssertFalse(save.isEnabled)
        #if targetEnvironment(simulator)
        if let before, let after = numberedAssets() {
            let additions = after.filter { before[$0.key] == nil }
            XCTAssertEqual(additions.values.sorted(), ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
        }
        #endif

        let share = app.buttons["filmStill.share"].firstMatch
        if !share.isHittable { app.swipeUp() }
        share.tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), app.debugDescription)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "three-photo-share-sheet"
        attachment.lifetime = .keepAlways
        add(attachment)
        // 실제 외부 앱으로 전송하지 않는다.
        app.terminate()
    }

    #if targetEnvironment(simulator)
    /// 시뮬레이터 테스트 러너에 이미 읽기 권한이 있는 경우만 결과를 대조한다.
    private func numberedAssets() -> [String: String]? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "pixelWidth == 1080 AND pixelHeight == 1350")
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var result: [String: String] = [:]
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            if let filename = PHAssetResource.assetResources(for: asset).first?.originalFilename,
               filename.hasPrefix("ChalNa-0") {
                result[asset.localIdentifier] = filename
            }
        }
        return result
    }
    #endif

    func testPrintStrengthStaysWithThePhotoAcrossFormatsAndLayouts() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let home = createFilm(in: app, title: "바닷빛", keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        let color = app.buttons["filmStill.color"].firstMatch
        XCTAssertTrue(color.waitForExistence(timeout: 10))
        color.tap()
        let warm = app.buttons["filmStill.print.sunset"].firstMatch
        XCTAssertTrue(warm.waitForExistence(timeout: 8))
        warm.tap()
        XCTAssertTrue(warm.isSelected)

        let slider = app.sliders["filmStill.intensity"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let initial = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0.35)
        let chosen = slider.value as? String
        XCTAssertNotNil(chosen)
        XCTAssertNotEqual(initial, chosen)
        app.buttons["filmStill.feed"].firstMatch.tap()
        app.buttons["filmStill.strip"].firstMatch.tap()
        XCTAssertTrue(warm.isSelected)
        XCTAssertEqual(slider.value as? String, chosen)
        XCTAssertFalse(app.buttons["filmStill.cell.1"].exists)

        app.buttons["filmStill.scene"].firstMatch.tap()
        let cell = app.buttons["filmStill.cell.1"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.tap()
        color.tap()
        XCTAssertEqual(slider.value as? String, chosen)
        app.buttons["filmStill.print.original"].firstMatch.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        let silver = app.buttons["filmStill.print.silver"].firstMatch
        silver.tap()
        XCTAssertTrue(silver.isSelected)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].waitForExistence(timeout: 10))
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))
    }

    func testThreeFramesCanBeReplacedAndReframedIndependently() {
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let home = createFilm(in: app, title: "세 컷 여행", keepAppCopy: true)
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()

        let strip = app.buttons["filmStill.strip"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 12))
        strip.tap()
        let second = app.buttons["filmStill.cell.1"].firstMatch
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        second.tap()
        XCTAssertTrue(second.isSelected)
        let timeline = app.descendants(matching: .any)["filmStill.timeline"].firstMatch
        let originalTime = timeline.value as? String
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.76)).tap()
        let selectedTime = timeline.value as? String
        XCTAssertNotEqual(originalTime, selectedTime)
        let originalPosition = second.value as? String
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(
            forDuration: 0.1, thenDragTo: second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        XCTAssertNotEqual(second.value as? String, originalPosition)
        let crop = second.value as? String
        let black = app.buttons["filmStill.paper.black"].firstMatch
        XCTAssertTrue(black.isHittable)
        black.tap()
        XCTAssertTrue(black.isSelected)
        app.buttons["filmStill.feed"].firstMatch.tap()
        app.buttons["filmStill.single"].firstMatch.tap()
        XCTAssertFalse(second.exists)
        strip.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertEqual(second.value as? String, crop)
        XCTAssertEqual(timeline.value as? String, selectedTime)
        XCTAssertTrue(black.isSelected)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].waitForExistence(timeout: 8))
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))
    }

    #if targetEnvironment(simulator)
    func testCancelLoadingPhotoLibraryMovieThenImmediatelyRetry() throws {
        try XCTSkipUnless(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "사진 앱 읽기를 허용한 전용 테스트 시뮬레이터에서 실행합니다.")
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchEnvironment["CHALNA_UI_TEST_SLOW_FIRST_COPY"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-appLanguage", "ko",
                                "-filmStorageMode", "photosOnly", "-filmOutputResolution", "hd"]
        app.launch()
        let title = "다시 열기 " + UUID().uuidString.prefix(8)
        createFilm(in: app, title: title).tap()
        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10))
        XCTAssertTrue(poster.label.contains(title))
        poster.tap()
        let entry = app.buttons["filmStill.open"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        let cancel = app.buttons["filmDetail.cancelDownload"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        XCTAssertFalse(entry.isEnabled)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(entry.isEnabled)
        XCTAssertFalse(app.staticTexts["영상을 불러오지 못했어요"].exists)
        entry.tap()
        XCTAssertTrue(app.buttons["filmStill.share"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
    }

    func testDeletingExportFromPhotosKeepsFilmRecordAndDisablesPlayback() throws {
        try checkPlaybackAfterDeletingFromPhotos(keepAppCopy: false)
    }

    func testDeletingExportFromPhotosKeepsTheAppCopyPlayable() throws {
        try checkPlaybackAfterDeletingFromPhotos(keepAppCopy: true)
    }

    private func checkPlaybackAfterDeletingFromPhotos(keepAppCopy: Bool) throws {
        try XCTSkipUnless(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "사진 보관함 전체 접근을 허용한 전용 테스트 시뮬레이터에서 실행합니다.")
        let existingVideoIDs = videoAssetIDs()
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments += ["-AppleLanguages", "(ko)", "-filmStorageMode", keepAppCopy ? "appAndPhotos" : "photosOnly"]
        app.launch()

        let title = "삭제 테스트 " + UUID().uuidString.prefix(8)
        createFilm(in: app, title: title, keepAppCopy: keepAppCopy).tap()
        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10))
        XCTAssertTrue(poster.label.contains(title))
        poster.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let requestAccess = app.buttons["사진 접근 허용"].firstMatch
        if requestAccess.waitForExistence(timeout: 2) {
            requestAccess.tap()
            dismissPhotoPermissionAlert(springboard: springboard)
        }
        let play = app.buttons["완성된 영상 재생"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), app.debugDescription)
        play.tap()
        let close = app.buttons["닫기"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        // 테스트가 시작된 후 새로 추가된 찰나 내보내기 한 건만 삭제한다.
        let newVideoIDs = videoAssetIDs().subtracting(existingVideoIDs)
        let identifier = try XCTUnwrap(newVideoIDs.count == 1 ? newVideoIDs.first : nil, "테스트 영상이 정확히 한 건 추가되어야 한다")
        let asset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject)
        let isChalNaExport = PHAssetResource.assetResources(for: asset).contains { resource in
            let filename = resource.originalFilename
            let basename = (filename as NSString).deletingPathExtension
            return resource.type == .video && filename.hasPrefix("chalNa-") && filename.hasSuffix(".mp4")
                && UUID(uuidString: String(basename.dropFirst("chalNa-".count))) != nil
        }
        guard isChalNaExport else {
            XCTFail("테스트가 만든 찰나 영상만 삭제할 수 있어야 한다")
            return
        }

        let deletion = expectation(description: "테스트 영상 삭제")
        PHPhotoLibrary.shared().performChanges {
            let matching = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
            PHAssetChangeRequest.deleteAssets(matching)
        } completionHandler: { success, error in
            XCTAssertTrue(success, String(describing: error))
            deletion.fulfill()
        }
        let runnerPrompt = NSPredicate(format: "label CONTAINS %@", "ChalNaUITests-Runner")
        let runnerAlert = springboard.alerts.matching(runnerPrompt).firstMatch
        let delete = runnerAlert.buttons.matching(NSPredicate(
            format: "label IN %@", ["Delete", "Delete Video", "삭제", "비디오 삭제", "동영상 삭제"]
        )).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 20), springboard.debugDescription)
        delete.tap()
        wait(for: [deletion], timeout: 10)
        XCTAssertFalse(videoAssetIDs().contains(identifier))

        let warning = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "사진 앱에서 영상이 삭제되어 재생할 수 없어요"
        )).firstMatch
        if keepAppCopy {
            XCTAssertFalse(warning.exists)
            XCTAssertTrue(app.buttons["공유하기"].exists)
            play.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
            close.tap()
            return
        }
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts[title].exists)
        XCTAssertFalse(play.exists)
        XCTAssertFalse(app.buttons["공유하기"].exists)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "film-deleted-from-photos"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func videoAssetIDs() -> Set<String> {
        let videos = PHAsset.fetchAssets(with: .video, options: nil)
        return Set((0..<videos.count).map { videos.object(at: $0).localIdentifier })
    }
    #endif

    private func createFilm(in app: XCUIApplication, title filmTitle: String,
                            keepAppCopy: Bool = false, feed: Bool = false,
                            checkColor: Bool = false) -> XCUIElement {
        // 홈 → 새 Vlog
        let newVlog = app.buttons["home.newFilm"].firstMatch
        XCTAssertTrue(newVlog.waitForExistence(timeout: 10), "홈의 새 Vlog 버튼")
        newVlog.tap()

        let title = app.textFields["picker.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(filmTitle + "\n")

        // dev fixture 2개 선택 → Timeline
        let firstAsset = app.buttons.matching(NSPredicate(format: "label CONTAINS '협재 바다'")).firstMatch
        XCTAssertTrue(firstAsset.waitForExistence(timeout: 10), "dev fixture: 협재 바다")
        firstAsset.tap()
        let secondAsset = app.buttons.matching(NSPredicate(format: "label CONTAINS '카페 테이블'")).firstMatch
        XCTAssertTrue(secondAsset.waitForExistence(timeout: 5), "dev fixture: 카페 테이블")
        secondAsset.tap()

        let confirm = app.buttons.matching(identifier: "picker.confirm").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Timeline으로 버튼")
        confirm.tap()

        // Timeline → 저장 (Export 진입 + 합성 시작)
        let save = app.buttons["timeline.export"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15), "Timeline 저장 버튼")
        save.tap()
        let startExport = app.buttons["필름 만들기"].firstMatch
        XCTAssertTrue(startExport.waitForExistence(timeout: 8))
        if checkColor {
            let stamp = app.buttons["export.stamp"].firstMatch
            XCTAssertTrue(stamp.waitForExistence(timeout: 8))
            XCTAssertEqual(stamp.value as? String, "날짜와 시각")
            for choice in ["날짜만", "표시 안 함"] {
                stamp.tap()
                let option = app.buttons[choice].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout: 5))
                option.tap()
                XCTAssertTrue(stamp.waitForExistence(timeout: 4))
                XCTAssertEqual(stamp.value as? String, choice)
            }
            let quota = app.staticTexts["export.quotaNotice"].firstMatch
            XCTAssertTrue(quota.waitForExistence(timeout: 4))
            XCTAssertTrue(app.windows.firstMatch.frame.contains(quota.frame))
            XCTAssertLessThanOrEqual(quota.frame.maxY, startExport.frame.minY)
            let sound = app.buttons["export.audio"].firstMatch
            XCTAssertTrue(sound.waitForExistence(timeout: 6))
            XCTAssertEqual(sound.value as? String, "원음 그대로")
            if !sound.isHittable { app.swipeUp() }
            for choice in ["50%", "25%", "무음"] {
                sound.tap()
                let item = app.buttons[choice].firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 6))
                item.tap()
                XCTAssertTrue(sound.waitForExistence(timeout: 4))
                XCTAssertEqual(sound.value as? String, choice)
            }
            XCTAssertTrue(app.staticTexts["export.audioHint"].firstMatch.label.contains("소리 없이"))
            if !app.buttons["export.color"].firstMatch.isHittable { app.swipeDown() }
            checkFilmColor(in: app)
        }
        if feed {
            let story = app.buttons["export.aspect.story"].firstMatch
            let feedButton = app.buttons["export.aspect.feed"].firstMatch
            XCTAssertTrue(story.waitForExistence(timeout: 6))
            XCTAssertTrue(story.isSelected)
            XCTAssertTrue(app.staticTexts["720 × 1280 · 30fps"].exists)
            feedButton.tap()
            XCTAssertTrue(feedButton.isSelected)
            XCTAssertTrue(app.staticTexts["720 × 900 · 30fps"].waitForExistence(timeout: 6))
        }
        if checkColor {
            XCTAssertTrue(app.buttons["export.color"].firstMatch.label.contains("노을"))
            XCTAssertEqual(app.buttons["export.stamp"].firstMatch.value as? String, "표시 안 함")
            XCTAssertEqual(app.buttons["export.audio"].firstMatch.value as? String, "무음")
        }
        startExport.tap()

        // 사진 앱에 저장하고 홈에 필름 기록을 추가할 때까지 기다린다.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let goHome = app.buttons["내 필름으로"].firstMatch
        let archived = app.staticTexts[keepAppCopy ? "앱에 영상을 저장했어요" : "홈에 추가했어요"].firstMatch
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            dismissPhotoPermissionAlert(springboard: springboard)
            if archived.exists && goHome.exists && goHome.isEnabled && goHome.isHittable { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(archived.exists, "필름이 120초 안에 앱 보관함에 저장되지 않았다. \(app.debugDescription)")
        dismissPhotoPermissionAlert(springboard: springboard)
        XCTAssertTrue(goHome.exists && goHome.isEnabled && goHome.isHittable, "앱에 보관한 필름의 홈 이동 버튼이 비활성이다")
        return goHome
    }

    private func assertDailyLimit(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts["필름 생성 한도에 도달했어요"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(alert.staticTexts["영상은 하루에 2번까지 만들 수 있어요."].exists, file: file, line: line)
        alert.buttons["확인"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertFalse(app.textFields["picker.title"].isHittable, "미디어 선택기를 열면 안 된다", file: file, line: line)
    }

    /// 사진 보관함 권한 시스템 알럿이 떠 있으면 허용으로 닫는다 (ko/en 시스템 언어 모두).
    private func dismissPhotoPermissionAlert(springboard: XCUIApplication) {
        let allow = springboard.alerts.buttons.matching(NSPredicate(
            format: "label IN %@", ["허용", "Allow", "모든 사진에 대한 접근 허용", "Allow Access to All Photos",
                                     "전체 접근 허용", "Allow Full Access", "사진 추가만 허용", "Allow Adding Photos Only"]
        )).firstMatch
        if allow.exists {
            allow.tap()
        }
    }
}
