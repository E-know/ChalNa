#if targetEnvironment(simulator)
import Photos
import XCTest

@MainActor
final class PhotoPrintUITests: XCTestCase {
    private func selectPhotos(_ count: Int, in app: XCUIApplication) throws {
        continueAfterFailure = false
        let simulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(simulator.hasPrefix("ChalNa-") && simulator.hasSuffix("-Studio"),
                          "사진 테스트 전용 ChalNa-…-Studio 시뮬레이터에서만 실행합니다.")
        try XCTSkipUnless(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "테스트 사진을 설치한 전용 시뮬레이터에서만 실행합니다.")
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ko)", "-appLanguage", "ko"]
        app.launch()
        let open = app.buttons["home.printPhotos"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        let photos = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(photos.element(boundBy: count - 1).waitForExistence(timeout: 10))
        for index in 0..<count { photos.element(boundBy: index).tap() }
        let confirm = app.buttons["완료"].firstMatch
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["filmStill.save"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["filmStill.timeline"].exists)
    }

    func testSelectTwoPhotosInOrderAndSaveBothPrints() throws {
        let app = XCUIApplication()
        try selectPhotos(2, in: app)
        let strip = app.buttons["filmStill.strip"].firstMatch
        XCTAssertTrue(strip.isSelected)
        XCTAssertTrue(app.buttons["filmStill.cell.1"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["filmStill.cell.2"].exists)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "photo-pair"
        preview.lifetime = .keepAlways
        add(preview)

        let series = app.buttons["filmStill.series"].firstMatch
        XCTAssertTrue(series.label.contains("두 장"))
        series.tap()
        app.buttons["filmStill.feed"].firstMatch.tap()
        let second = app.buttons["photoPrint.slot.1"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(app.buttons["photoPrint.slot.2"].exists)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(save.label.contains("두 장"))
        let separate = XCTAttachment(screenshot: app.screenshot())
        separate.name = "photo-pair-separate"
        separate.lifetime = .keepAlways
        add(separate)
        let before = feedPrints()
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 12))
        let additions = feedPrints().filter { before[$0.key] == nil }
        XCTAssertEqual(additions.values.sorted(), ["ChalNa-01.jpg", "ChalNa-02.jpg"])
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.newFilm"].firstMatch.waitForExistence(timeout: 6))
    }

    private func feedPrints() -> [String: String] {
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

    func testSinglePhotoOpensWithColorAndKeepsCoverAfterRotation() throws {
        let app = XCUIApplication()
        try selectPhotos(1, in: app)
        XCTAssertFalse(app.buttons["filmStill.strip"].exists)
        XCTAssertFalse(app.buttons["filmStill.scene"].exists)
        XCTAssertTrue(app.buttons["filmStill.color"].firstMatch.isSelected)
        app.buttons["filmStill.print.tide"].firstMatch.tap()
        app.buttons["filmStill.cover"].firstMatch.tap()
        let ink = app.buttons["filmStill.cover.ink"].firstMatch
        ink.tap()
        defer { XCUIDevice.shared.orientation = .portrait }
        let window = app.windows.firstMatch
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in window.frame.width > window.frame.height }
        wait(for: [XCTNSPredicateExpectation(predicate: wide, object: nil)], timeout: 8)
        XCTAssertTrue(ink.isHittable)
        XCTAssertTrue(ink.wait(for: \.isSelected, toEqual: true, timeout: 6))
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "photo-landscape"
        landscape.lifetime = .keepAlways
        add(landscape)
        XCUIDevice.shared.orientation = .portrait
        let tall = NSPredicate { _, _ in window.frame.width < window.frame.height }
        wait(for: [XCTNSPredicateExpectation(predicate: tall, object: nil)], timeout: 8)
        XCTAssertTrue(ink.wait(for: \.isSelected, toEqual: true, timeout: 6))
        app.buttons["filmStill.color"].firstMatch.tap()
        XCTAssertTrue(app.buttons["filmStill.print.tide"].firstMatch.isSelected)
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 6))
    }

    func testThreePhotosSwitchFromStripToSingleToSeries() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let thirdCell = app.buttons["filmStill.cell.2"].firstMatch
        XCTAssertTrue(thirdCell.waitForExistence(timeout: 8))
        thirdCell.tap()
        app.buttons["filmStill.single"].firstMatch.tap()
        let third = app.buttons["photoPrint.slot.2"].firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        third.tap()
        XCTAssertTrue(third.isSelected)
        app.buttons["filmStill.series"].firstMatch.tap()
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(save.label.contains("세 장"))
        XCTAssertTrue(app.buttons["photoPrint.slot.0"].firstMatch.exists)
        XCTAssertTrue(app.buttons["photoPrint.slot.1"].firstMatch.exists)
        XCTAssertTrue(third.exists)
        app.buttons["filmStill.color"].firstMatch.tap()
        let first = app.buttons["photoPrint.slot.0"].firstMatch
        first.tap()
        XCTAssertTrue(first.isSelected)
        app.buttons["filmStill.cover"].firstMatch.tap()
        third.tap()
        XCTAssertTrue(third.isSelected)
        app.buttons["filmStill.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 6))
    }

    func testTwoStillPhotosBecomeASixSecondFeedFilm() throws {
        continueAfterFailure = false
        let simulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(simulator.hasPrefix("ChalNa-") && simulator.hasSuffix("-Studio") &&
                          PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "사진을 준비한 전용 시뮬레이터에서만 실행합니다.")
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchEnvironment["CHALNA_UI_TEST_SYSTEM_PICKER"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ko)", "-appLanguage", "ko", "-filmStorageMode", "appAndPhotos"]
        app.launch()
        let open = app.buttons["home.newFilm"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let library = app.buttons["picker.openLibrary"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        library.tap()
        let images = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(images.element(boundBy: 1).waitForExistence(timeout: 10))
        let grid = images.matching(NSPredicate(format: "(label BEGINSWITH %@ OR label BEGINSWITH %@) AND NOT (label CONTAINS %@)", "사진", "Photo", "Live"))
        XCTAssertTrue(grid.element(boundBy: 1).waitForExistence(timeout: 10))
        grid.element(boundBy: 0).tap()
        grid.element(boundBy: 1).tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["추가", "완료", "Add", "Done"])).firstMatch
        XCTAssertTrue(done.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        done.tap()
        let edit = app.buttons["picker.confirm"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 35))
        XCTAssertTrue(edit.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertTrue(edit.label.contains("2"))
        let selection = XCTAttachment(screenshot: app.screenshot())
        selection.name = "still-film-selection"
        selection.lifetime = .keepAlways
        add(selection)
        edit.tap()
        let export = app.buttons["timeline.export"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        let timeline = XCTAttachment(screenshot: app.screenshot())
        timeline.name = "still-film-timeline"
        timeline.lifetime = .keepAlways
        add(timeline)
        export.tap()
        let feed = app.buttons["export.aspect.feed"].firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout: 8))
        feed.tap()
        app.buttons["필름 만들기"].firstMatch.tap()
        let archived = app.staticTexts["앱에 영상을 저장했어요"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 90))
        let home = app.buttons["내 필름으로"].firstMatch
        XCTAssertTrue(home.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        home.tap()
        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10))
        XCTAssertTrue(poster.label.contains("00:06"))
        poster.tap()
        let manage = app.buttons["필름 관리"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.tap()
        let stats = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "사진 2장")).firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout: 9))
        XCTAssertTrue(stats.label.contains("동영상 0개"))
        let cover = XCTAttachment(screenshot: app.screenshot())
        cover.name = "still-film-cover"
        cover.lifetime = .keepAlways
        add(cover)
    }

    func testPanoramaSavesAllThreePagesWhenSecondPageIsEnlarged() throws {
        let app = XCUIApplication()
        try selectPhotos(1, in: app)
        app.buttons["filmStill.cover"].firstMatch.tap()
        app.buttons["filmStill.cover.ink"].firstMatch.tap()
        app.buttons["filmStill.panorama"].firstMatch.tap()
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(save.label.contains("두 장"))
        XCTAssertFalse(app.buttons["filmStill.cover"].exists)
        XCTAssertFalse(app.buttons["filmStill.style"].exists)
        let two = XCTAttachment(screenshot: app.screenshot())
        two.name = "panorama-pair"
        two.lifetime = .keepAlways
        add(two)
        app.buttons["panorama.count.3"].firstMatch.tap()
        let crop = app.descendants(matching: .any)["panorama.crop"].firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 10))
        let start = crop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = crop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.1, thenDragTo: end)
        let center = app.buttons["panorama.center"].firstMatch
        XCTAssertTrue(center.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        center.tap()
        XCTAssertFalse(center.isEnabled)
        app.buttons["panorama.page.2"].firstMatch.tap()
        app.buttons["filmStill.color"].firstMatch.tap()
        app.buttons["filmStill.print.sunset"].firstMatch.tap()
        XCTAssertTrue(app.buttons["panorama.page.2"].firstMatch.isSelected)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        XCTAssertTrue(save.label.contains("세 장"))
        let zoom = XCTAttachment(screenshot: app.screenshot())
        zoom.name = "panorama-color-zoom"
        zoom.lifetime = .keepAlways
        add(zoom)
        let before = feedPrints()
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 12))
        let additions = feedPrints().filter { before[$0.key] == nil }
        XCTAssertEqual(additions.values.sorted(), ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
        app.buttons["filmStill.composition"].firstMatch.tap()
        app.buttons["panorama.page.0"].firstMatch.tap()
        let pages = XCTAttachment(screenshot: app.screenshot())
        pages.name = "panorama-saved"
        pages.lifetime = .keepAlways
        add(pages)
        XCTAssertFalse(save.isEnabled)
        app.buttons["filmStill.single"].firstMatch.tap()
        XCTAssertTrue(app.buttons["filmStill.cover.ink"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["filmStill.story"].firstMatch.isSelected)
        app.buttons["filmStill.close"].firstMatch.tap()
    }
}
#endif
