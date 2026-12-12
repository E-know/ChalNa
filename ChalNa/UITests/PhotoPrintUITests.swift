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
