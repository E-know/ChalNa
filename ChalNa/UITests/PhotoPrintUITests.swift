#if targetEnvironment(simulator)
import Photos
import XCTest

@MainActor
final class PhotoPrintUITests: XCTestCase {
    private func selectPhotos(_ count: Int, in app: XCUIApplication, language: String = "ko",
                              largeType: Bool = false) throws {
        try selectPhotos(in: app, language: language, largeType: largeType) { photos in
            (0..<count).map { photos.element(boundBy: $0) }
        }
    }

    /// `order`는 선택기 격자의 사진 목록에서 탭할 사진을 고른 순서대로 돌려준다.
    private func selectPhotos(in app: XCUIApplication, language: String = "ko", largeType: Bool = false,
                              order: (XCUIElementQuery) -> [XCUIElement]) throws {
        let photos = try openPicker(in: app, language: language, largeType: largeType)
        for photo in order(photos) { pick(photo, in: app) }
        confirmPicker(in: app)
    }

    /// 선택기 격자에서 화면에 보이는 칸인지. 격자는 보이는 칸 근처까지 요소로 만들어 두므로
    /// 있다고 해서 화면 안에 있는 것은 아니다. 위 머리글과 아래 도구 막대를 뺀 자리만 본다.
    private func isOnScreen(_ photo: XCUIElement, in app: XCUIApplication) -> Bool {
        guard photo.exists else { return false }
        let visible = app.windows.firstMatch.frame.inset(by: UIEdgeInsets(top: 170, left: 0, bottom: 110, right: 0))
        return visible.contains(CGPoint(x: photo.frame.midX, y: photo.frame.midY))
    }

    /// 앞선 테스트가 저장한 인화가 보관함 위쪽에 쌓이면 Live Photo가 화면 아래로 밀린다. 찾을 때까지 내려 본다.
    private func pick(_ photo: XCUIElement, in app: XCUIApplication) {
        let grid = app.otherElements["PXGGridLayout-Group"].firstMatch
        for _ in 0..<12 where !isOnScreen(photo, in: app) { grid.swipeUp() }
        XCTAssertTrue(isOnScreen(photo, in: app))
        photo.tap()
    }

    private func confirmPicker(in app: XCUIApplication) {
        let confirm = app.buttons.matching(NSPredicate(format: "label IN %@", ["추가", "완료", "Add", "Done"])).firstMatch
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["filmStill.save"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["filmStill.timeline"].exists)
    }

    /// 홈에서 라이브 포토카드를 눌러 선택기를 연다. 필름 만들기처럼 전체 화면이어야 한다.
    private func openPicker(in app: XCUIApplication, language: String = "ko",
                            largeType: Bool = false) throws -> XCUIElementQuery {
        continueAfterFailure = false
        let simulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(simulator.hasPrefix("ChalNa-") && simulator.hasSuffix("-Studio"),
                          "사진 테스트 전용 ChalNa-…-Studio 시뮬레이터에서만 실행합니다.")
        try XCTSkipUnless(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "테스트 사진을 설치한 전용 시뮬레이터에서만 실행합니다.")
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ko)", "-appLanguage", language]
        if largeType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        }
        app.launch()
        let open = app.buttons["home.printPhotos"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        let photos = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        assertPickerCoversTheStatusBar(in: app)
        return photos
    }

    /// 전체 화면이면 상태 막대 뒤까지 선택기의 흰 바탕(255)이다. 시트로 뜨면 그 자리에 뒤로 물러난 홈
    /// (종이색 #F8F6F0 이하, 어둡게 가려짐)이 보인다. 홈 버튼은 전체 화면 커버 아래에서도 접근성 트리에
    /// 남아 있어(`exists` 가 계속 true, 실측) 요소로는 구별할 수 없다.
    private func assertPickerCoversTheStatusBar(in app: XCUIApplication,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let points = [CGPoint(x: 6, y: 24), CGPoint(x: window.width - 6, y: 24)]
        var last: [Int] = []
        let covered = NSPredicate { _, _ in
            // 선택기는 다른 프로세스의 화면이라 앱 스크린샷이 아니라 화면 전체를 찍는다.
            guard let image = XCUIScreen.main.screenshot().image.cgImage else { return false }
            let scale = CGFloat(image.width) / window.width
            last = points.map { point in
                let rgba = Self.pixel(image, x: Int(point.x * scale), y: Int(point.y * scale))
                return Int(rgba.min()!)
            }
            return last.allSatisfy { $0 >= 250 }
        }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: covered, object: nil)], timeout: 6)
        XCTAssertEqual(result, .completed, "선택기는 전체 화면으로 떠야 한다. 상태 막대 뒤 밝기 \(last)",
                       file: file, line: line)
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: 4)
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [0, 0, 0] }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(rgba.prefix(3))
    }

    func testPickerCoversTheWholeScreenAndCancelReturnsHome() throws {
        let app = XCUIApplication()
        _ = try openPicker(in: app)
        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "print-picker-full-screen"
        picker.lifetime = .keepAlways
        add(picker)
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["취소", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        let open = app.buttons["home.printPhotos"].firstMatch
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // 다시 열어도 같은 전체 화면 선택기다.
        open.tap()
        XCTAssertTrue(app.otherElements["PXGGridLayout-Group"].firstMatch.images.firstMatch.waitForExistence(timeout: 10))
        assertPickerCoversTheStatusBar(in: app)
    }

    func testSelectTwoPhotosInOrderAndSaveBothPrints() throws {
        let app = XCUIApplication()
        try selectPhotos(2, in: app)
        let strip = app.buttons["filmStill.strip"].firstMatch
        XCTAssertTrue(strip.isSelected)
        XCTAssertTrue(app.buttons["photoPrint.cell.1"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["photoPrint.cell.2"].exists)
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

    func testPaletteFromThreePhotosSurvivesSwitchToNumberedFeedSeries() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let save = app.buttons["filmStill.save"].firstMatch
        tap(app.buttons["filmStill.feed"].firstMatch)
        tap(app.buttons["filmStill.cover"].firstMatch)
        let palette = app.buttons["filmStill.cover.palette"].firstMatch
        tap(palette)
        XCTAssertTrue(palette.wait(for: \.isSelected, toEqual: true, timeout: 8))
        let title = app.textFields["filmStill.coverTitle"].firstMatch
        tap(title)
        title.typeText("Jeju, late summer\n")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 8))
        saveScreenshot("photo-palette-strip", in: app)

        tap(app.buttons["filmStill.series"].firstMatch)
        XCTAssertTrue(palette.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertEqual(title.value as? String, "Jeju, late summer")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        XCTAssertTrue(save.label.contains("세 장"), save.label)
        for index in 0..<3 {
            let page = app.buttons["photoPrint.slot.\(index)"].firstMatch
            tap(page)
            XCTAssertTrue(page.wait(for: \.isSelected, toEqual: true, timeout: 6))
            saveScreenshot("photo-palette-page-\(index + 1)", in: app)
        }

        let before = feedPrints()
        tap(save)
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 12))
        let added = feedPrints().filter { before[$0.key] == nil }
        XCTAssertEqual(added.values.sorted(), ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
        tap(app.buttons["filmStill.close"].firstMatch)
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 8))
    }

    func testThreeFeedPhotosKeepIndependentFramingAndSaveCenteredPrints() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let scroll = app.scrollViews.firstMatch
        let save = app.buttons["filmStill.save"].firstMatch
        let adjust = app.buttons["framing.adjust"].firstMatch
        let center = app.buttons["framing.center"].firstMatch
        let fit = app.buttons["framing.fit"].firstMatch
        let fill = app.buttons["framing.fill"].firstMatch

        // 작은 기기에서는 채우기 선택 후 위치 조정과 저장 버튼이 화면 아래로 내려간다.
        func reveal(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
            if !element.isHittable || element.frame.maxY > scroll.frame.maxY {
                if element.frame.midY < scroll.frame.midY { scroll.swipeDown() }
                else { scroll.swipeUp() }
            }
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 8))
        }

        func choose(_ id: String) {
            let button = app.buttons[id].firstMatch
            reveal(button)
            tap(button)
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 8), id)
        }

        choose("filmStill.feed")
        choose("filmStill.series")
        // 이전 테스트에서 저장된 4:5 사진도 백지의 사진 영역에는 맞지 않아 구도를 조절할 수 있다.
        choose("filmStill.cover")
        choose("filmStill.cover.white")
        choose("filmStill.framing")
        choose("photoPrint.slot.0")
        XCTAssertTrue(fit.isSelected)
        XCTAssertFalse(adjust.exists)
        choose("framing.fill")
        reveal(adjust)
        XCTAssertFalse(center.exists)
        tap(adjust)
        let moved = try adjustPhoto(in: app)
        XCTAssertTrue(center.waitForExistence(timeout: 8))
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        saveScreenshot("photo-framing-first-moved", in: app)

        choose("photoPrint.slot.1")
        XCTAssertTrue(fit.wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertFalse(fill.isSelected)
        XCTAssertTrue(adjust.waitForNonExistence(timeout: 6))
        XCTAssertFalse(center.exists)
        saveScreenshot("photo-framing-second-fit", in: app)

        // 첫 사진으로 돌아오면 그 사진의 위치가 그대로 있다.
        choose("photoPrint.slot.0")
        XCTAssertTrue(fill.wait(for: \.isSelected, toEqual: true, timeout: 6))
        reveal(adjust)
        tap(adjust)
        let canvas = app.descendants(matching: .any)["photoAdjust.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        XCTAssertEqual(canvas.value as? String, moved)
        tap(app.buttons["photoAdjust.cancel"].firstMatch)
        XCTAssertTrue(canvas.waitForNonExistence(timeout: 8))
        reveal(center)
        tap(center)
        XCTAssertTrue(center.waitForNonExistence(timeout: 6))
        XCTAssertTrue(fill.isSelected)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertTrue(save.label.contains("세 장"), save.label)
        reveal(save)
        saveScreenshot("photo-framing-first-centered", in: app)

        let before = feedPrints()
        tap(save)
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(save.isEnabled)
        saveScreenshot("photo-framing-saved", in: app)
        let additions = feedPrints().filter { before[$0.key] == nil }
        XCTAssertEqual(additions.values.sorted(), ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
        tap(app.buttons["filmStill.close"].firstMatch)
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 8))
    }

    func testPaletteUsesTwoRowsForLargeTypeAndLocalizedTitle() throws {
        let app = XCUIApplication()
        for (language, label) in [("ja", "パレット"), ("en", "Palette")] {
            try selectPhotos(1, in: app, language: language, largeType: true)
            tap(app.buttons["filmStill.cover"].firstMatch)
            let palette = app.buttons["filmStill.cover.palette"].firstMatch
            let none = app.buttons["filmStill.cover.none"].firstMatch
            XCTAssertTrue(palette.waitForExistence(timeout: 8))
            XCTAssertEqual(palette.label, label)
            XCTAssertGreaterThan(palette.frame.minY, none.frame.midY)
            XCTAssertGreaterThanOrEqual(palette.frame.height, 44)
            if !palette.isHittable { app.scrollViews.firstMatch.swipeUp() }
            tap(palette)
            XCTAssertTrue(palette.wait(for: \.isSelected, toEqual: true, timeout: 6))
            XCTAssertTrue(app.textFields["filmStill.coverTitle"].firstMatch.waitForExistence(timeout: 5))
            let save = app.buttons["filmStill.save"].firstMatch
            if !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
            XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 8))
            saveScreenshot("photo-palette-large-\(language)", in: app)
            app.terminate()
        }
    }

    func testSinglePrintFramingReadsWellInEnglishAndJapaneseWithLargeType() throws {
        let app = XCUIApplication()
        for (language, cropLabel, fillLabel, adjustLabel, applyLabel) in [
            ("en", "Crop", "Fill", "Adjust position", "Apply"), ("ja", "構図", "全面に表示", "位置を調整", "適用"),
        ] {
            try selectPhotos(1, in: app, language: language, largeType: true)
            let crop = app.buttons["filmStill.framing"].firstMatch
            let fit = app.buttons["framing.fit"].firstMatch
            let fill = app.buttons["framing.fill"].firstMatch
            let adjust = app.buttons["framing.adjust"].firstMatch
            let save = app.buttons["filmStill.save"].firstMatch
            tap(crop)
            XCTAssertEqual(crop.label, cropLabel)
            XCTAssertTrue(fit.wait(for: \.isSelected, toEqual: true, timeout: 6))
            XCTAssertFalse(adjust.exists)
            XCTAssertEqual(fill.label, fillLabel)
            if !fill.isHittable { app.scrollViews.firstMatch.swipeUp() }
            tap(fill)
            XCTAssertTrue(fill.wait(for: \.isSelected, toEqual: true, timeout: 6))
            XCTAssertTrue(adjust.waitForExistence(timeout: 8))
            XCTAssertEqual(adjust.label, adjustLabel)
            if !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(adjust.isHittable)
            saveScreenshot("photo-framing-large-\(language)", in: app)
            // 위치 조정 화면도 가장 큰 글자에서 적용·초기화에 손이 닿는다.
            tap(adjust)
            let apply = app.buttons["photoAdjust.apply"].firstMatch
            XCTAssertTrue(apply.waitForExistence(timeout: 8))
            XCTAssertTrue(app.navigationBars[adjustLabel].firstMatch.exists)
            XCTAssertEqual(apply.label, applyLabel)
            XCTAssertTrue(apply.isHittable && app.buttons["photoAdjust.reset"].firstMatch.isHittable)
            saveScreenshot("photo-adjust-large-\(language)", in: app)
            tap(app.buttons["photoAdjust.cancel"].firstMatch)
            XCTAssertTrue(apply.waitForNonExistence(timeout: 8))

            tap(app.buttons["filmStill.panorama"].firstMatch)
            XCTAssertFalse(crop.exists)
            tap(app.buttons["filmStill.single"].firstMatch)
            tap(crop)
            XCTAssertTrue(fill.wait(for: \.isSelected, toEqual: true, timeout: 8))
            tap(fit)
            XCTAssertTrue(adjust.waitForNonExistence(timeout: 8))
            app.terminate()
        }
    }

    /// 라이브 포토카드의 네 탭을 영어·일본어 큰 글자로 연다. 카탈로그에 없는 문구는 한국어 키가 그대로 나오므로
    /// 한국어 실행에서는 보이지 않는다. 탭마다 새 컨트롤과 저장 버튼에 손이 닿아야 한다.
    func testPhotocardTabsReadWellInEnglishAndJapaneseWithLargeType() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let expected: [(language: String, title: String, tabs: [String], replace: String, fill: String, all: String)] = [
            ("en", "Live Photocard", ["Photo", "Layout", "Color", "Cover"], "Replace", "Fill", "All photos"),
            ("ja", "ライブフォトカード", ["写真", "レイアウト", "色合い", "表紙"], "変更", "全面に表示", "すべての写真"),
        ]
        for (language, title, tabs, replace, fill, all) in expected {
            try selectPhotos(3, in: app, language: language, largeType: true)
            XCTAssertEqual(app.navigationBars.firstMatch.identifier, title)
            let ids = ["filmStill.scene", "filmStill.layout", "filmStill.color", "filmStill.cover"]
            let save = app.buttons["filmStill.save"].firstMatch
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            let checks: [(tab: Int, control: String, label: String)] = [
                (0, "photoPrint.replace", replace), (1, "photoPrint.style.fill", fill), (2, "photoPrint.gradeScope.all", all),
            ]
            for (index, id) in ids.enumerated() {
                let tab = app.buttons[id].firstMatch
                if !tab.isHittable { app.scrollViews.firstMatch.swipeDown() }
                tap(tab)
                XCTAssertEqual(tab.label, tabs[index])
                if let check = checks.first(where: { $0.tab == index }) {
                    let control = app.buttons[check.control].firstMatch
                    XCTAssertTrue(control.waitForExistence(timeout: 6), check.control)
                    XCTAssertEqual(control.label, check.label)
                    if !control.isHittable { app.scrollViews.firstMatch.swipeUp() }
                    XCTAssertTrue(control.isHittable, check.control)
                }
                if !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
                XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 6), id)
                saveScreenshot("photocard-large-\(language)-\(index)", in: app)
            }
            app.terminate()
        }
    }

    /// Live Photo 두 장과 일반 사진 한 장을 Live, 일반, Live 순서로 고른다. 세 칸이 모두 움직인다.
    /// 일반 사진 칸은 천천히 확대·축소되고 안내 문구에 번호가 나온다.
    /// 시뮬레이터 보관함에 Live Photo가 없으면 건너뛴다(대표 JPEG와 쌍 MOV를 `simctl addmedia`로 넣는다).
    func testLivePhotosAndPlainPhotoAllMoveInTheStrip() throws {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue)
        try XCTSkipUnless(PHAsset.fetchAssets(with: .image, options: options).count >= 2,
                          "Live Photo 두 장을 넣은 시뮬레이터에서만 실행합니다.")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let photos = try openPicker(in: app)
        let live = photos.matching(NSPredicate(format: "label CONTAINS[c] %@", "Live"))
        let plain = photos.matching(NSPredicate(format: "NOT (label CONTAINS[c] %@)", "Live"))
        pick(live.element(boundBy: 0), in: app)
        // Live Photo가 보이는 자리에서 화면 안의 일반 사진을 고른다.
        let onScreenPlain = plain.allElementsBoundByIndex.first { isOnScreen($0, in: app) }
        pick(try XCTUnwrap(onScreenPlain, "Live Photo 근처에 일반 사진이 없습니다."), in: app)
        pick(live.element(boundBy: 1), in: app)
        confirmPicker(in: app)
        // 켬·끔 특성이 있어 스위치로 보인다.
        let chip = app.switches["filmStill.motion"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertEqual(chip.value as? String, "끔")
        XCTAssertTrue(app.buttons["photoPrint.cell.0"].firstMatch.exists)
        tap(chip)
        XCTAssertEqual(chip.value as? String, "켬")
        let share = app.buttons["filmStill.share"].firstMatch
        let progress = app.descendants(matching: .any)["filmStill.motionProgress"].firstMatch
        XCTAssertTrue(share.wait(for: \.label, toEqual: "영상 공유", timeout: 10), share.label)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 60))
        XCTAssertFalse(progress.exists)
        let zoom = app.staticTexts["filmStill.zoomPhotos"].firstMatch
        XCTAssertTrue(zoom.exists)
        XCTAssertTrue(zoom.label.contains("2번") && zoom.label.contains("확대"), zoom.label)
        saveScreenshot("motion-strip", in: app)

        tap(app.buttons["filmStill.series"].firstMatch)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.label, toEqual: "영상 3개 저장", timeout: 10), save.label)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 90))
        tap(app.buttons["photoPrint.slot.1"].firstMatch)
        saveScreenshot("motion-series-zoom-page", in: app)
        let before = savedVideos()
        tap(save)
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 20))
        // 사진 앱의 변경은 저장 완료 표시보다 늦게 테스트 프로세스에 반영될 수 있다.
        let arrived = NSPredicate { [self] _, _ in savedVideos().count >= before.count + 3 }
        wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 20)
        let added = savedVideos().filter { before[$0.key] == nil }
        XCTAssertEqual(added.values.sorted(), ["ChalNa-01.mp4", "ChalNa-02.mp4", "ChalNa-03.mp4"])
        // 편집기를 닫지 않는다. 앱이 종료돼도 임시 영상이 남아 호스트에서 검사 도구를 돌릴 수 있다.
    }

    /// 사진 줄에서 순서 바꾸기·빼기·추가·교체를 하고, 배치와 사진별 색감을 바꿔 저장한다.
    /// 사진별 색감이 순서를 따라가는지는 색감 범위의 값(`따로 정한 색감`)으로 확인한다.
    func testPhotocardTrayLayoutAndPerPhotoColor() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        XCTAssertEqual(app.navigationBars.firstMatch.identifier, "라이브 포토카드")
        let scene = app.buttons["filmStill.scene"].firstMatch
        let color = app.buttons["filmStill.color"].firstMatch
        let layout = app.buttons["filmStill.layout"].firstMatch
        XCTAssertTrue(scene.isSelected && layout.exists)
        XCTAssertFalse(app.buttons["filmStill.framing"].exists)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))

        // 세 번째 사진에만 색감을 준다.
        tap(color)
        tap(app.buttons["photoPrint.gradeScope.2"].firstMatch)
        tap(app.buttons["filmStill.print.tide"].firstMatch)
        let matchAll = app.buttons["photoPrint.gradeMatchAll"].firstMatch
        XCTAssertTrue(matchAll.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["photoPrint.gradeScope.2"].firstMatch.value as? String, "따로 정한 색감")
        saveScreenshot("photocard-color-scope", in: app)

        // 길게 눌러 맨 앞으로 끈다. 색감이 사진을 따라 1번이 된다.
        tap(scene)
        let last = app.buttons["photoPrint.slot.2"].firstMatch
        let first = app.buttons["photoPrint.slot.0"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        // 시스템 끌어 놓기다. 시뮬레이터에서는 놓기 전에 잠시 머물러야 놓기가 전달된다(0.4초는 놓기가 오지 않았다, 실측).
        last.press(forDuration: 0.8, thenDragTo: first, withVelocity: .slow, thenHoldForDuration: 1.5)
        tap(color)
        let movedScope = app.buttons["photoPrint.gradeScope.0"].firstMatch
        let moved = NSPredicate { _, _ in movedScope.exists && movedScope.value as? String == "따로 정한 색감" }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 6),
                       .completed, "\(String(describing: movedScope.value))")
        XCTAssertEqual(app.buttons["photoPrint.gradeScope.2"].firstMatch.value as? String, "")
        tap(scene)
        saveScreenshot("photocard-reordered", in: app)

        // 빼면 두 컷, 더하면 다시 세 컷.
        tap(app.buttons["photoPrint.slot.1"].firstMatch)
        tap(app.buttons["photoPrint.remove"].firstMatch)
        XCTAssertTrue(app.buttons["photoPrint.slot.2"].firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(layout.exists)
        tap(app.buttons["photoPrint.add"].firstMatch)
        try pickInEditor(app, index: 4)
        XCTAssertTrue(app.buttons["photoPrint.slot.2"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["photoPrint.add"].exists)

        // 교체는 한 장만 고른다.
        tap(app.buttons["photoPrint.slot.2"].firstMatch)
        tap(app.buttons["photoPrint.replace"].firstMatch)
        try pickInEditor(app, index: 5)
        XCTAssertTrue(app.buttons["photoPrint.slot.2"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["photoPrint.loadFailed"].exists)

        // 배치: 추천이 아닌 모양과 전체 보기를 고른다.
        tap(layout)
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "photoPrint.layout."))
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(candidates.count, 2)
        XCTAssertTrue(candidates.element(boundBy: 0).isSelected)
        let other = candidates.element(boundBy: 1)
        tap(other)
        XCTAssertTrue(other.wait(for: \.isSelected, toEqual: true, timeout: 6))
        let whole = app.buttons["photoPrint.style.whole"].firstMatch
        tap(whole)
        XCTAssertTrue(whole.wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        XCTAssertTrue(save.isHittable)
        saveScreenshot("photocard-layout-whole", in: app)
        tap(save)
        XCTAssertTrue(app.staticTexts["filmStill.saved"].firstMatch.waitForExistence(timeout: 12))
    }

    /// 편집기 안에서 다시 띄운 선택기에서 사진 한 장을 고른다. 한 장 선택은 고르는 즉시 닫힐 수 있다.
    private func pickInEditor(_ app: XCUIApplication, index: Int) throws {
        let photos = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        assertPickerCoversTheStatusBar(in: app)
        photos.element(boundBy: index).tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label IN %@", ["추가", "완료", "Add", "Done"])).firstMatch
        if confirm.waitForExistence(timeout: 2), confirm.isEnabled { confirm.tap() }
    }

    private func savedVideos() -> [String: String] {
        let assets = PHAsset.fetchAssets(with: .video, options: nil)
        var result: [String: String] = [:]
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            if let filename = PHAssetResource.assetResources(for: asset).first?.originalFilename,
               filename.hasPrefix("ChalNa") {
                result[asset.localIdentifier] = filename
            }
        }
        return result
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
        // 한 장에도 사진 탭이 있어 교체·추가할 수 있다. 배치 탭은 합본에만 있다.
        XCTAssertTrue(app.buttons["filmStill.scene"].exists)
        XCTAssertFalse(app.buttons["filmStill.layout"].exists)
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

    /// 합본의 칸을 누르면 필름의 `화면 조정`처럼 그 사진만 크게 띄운 `위치 조정` 화면이 열린다.
    /// 벌리고 밀면 값이 바뀌고, `적용`하면 칸에 남고 `취소`하면 버린다.
    func testStripCellOpensAdjustScreenAndAppliesOnlyOnApply() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let first = app.buttons["photoPrint.cell.0"].firstMatch
        let second = app.buttons["photoPrint.cell.1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertEqual(first.value as? String, "1×")

        tap(first)
        XCTAssertTrue(app.navigationBars["위치 조정"].firstMatch.waitForExistence(timeout: 8))
        saveScreenshot("photo-adjust-open", in: app)
        _ = try adjustPhoto(in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertNotEqual(first.value as? String, "1×")
        XCTAssertTrue(first.isSelected)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        saveScreenshot("photo-adjust-applied", in: app)

        // 사진 탭의 위치 조정 버튼은 고른 칸을 연다. 취소하면 바꾼 것을 버린다.
        tap(second)
        let canvas = app.descendants(matching: .any)["photoAdjust.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        canvas.pinch(withScale: 2, velocity: 1)
        XCTAssertNotEqual(canvas.value as? String, "확대 1× · 가로 50% · 세로 50%")
        tap(app.buttons["photoAdjust.cancel"].firstMatch)
        XCTAssertTrue(canvas.waitForNonExistence(timeout: 8))
        XCTAssertEqual(second.value as? String, "1×")
        let adjust = app.buttons["photoPrint.adjust"].firstMatch
        if !adjust.isHittable { app.scrollViews.firstMatch.swipeUp() }
        tap(adjust)
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        XCTAssertEqual(canvas.value as? String, "확대 1× · 가로 50% · 세로 50%")
        tap(app.buttons["photoAdjust.cancel"].firstMatch)
        XCTAssertTrue(canvas.waitForNonExistence(timeout: 8))
    }

    func testThreePhotosSwitchFromStripToSingleToSeries() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let thirdCell = app.buttons["photoPrint.cell.2"].firstMatch
        XCTAssertTrue(thirdCell.waitForExistence(timeout: 8))
        // 칸을 누르면 그 칸이 골라지고 위치 조정이 열린다. 취소하면 그대로 돌아온다.
        thirdCell.tap()
        let cancel = app.buttons["photoAdjust.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
        XCTAssertTrue(thirdCell.isSelected)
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
        // 색감 탭은 사진 줄 대신 색감 범위로 사진을 고른다.
        app.buttons["filmStill.color"].firstMatch.tap()
        let first = app.buttons["photoPrint.gradeScope.0"].firstMatch
        first.tap()
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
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

    private func launchPhotoFilm() throws -> XCUIApplication {
        continueAfterFailure = false
        let simulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(simulator.hasPrefix("ChalNa-") && simulator.hasSuffix("-Studio") &&
                          PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                          "일반 사진 세 장을 준비한 전용 시뮬레이터에서만 실행합니다.")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"
        app.launchEnvironment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] = "1"
        app.launchEnvironment["CHALNA_UI_TEST_SYSTEM_PICKER"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ko)", "-appLanguage", "ko",
                               "-filmStorageMode", "appAndPhotos", "-filmOutputResolution", "hd"]
        app.launch()
        tap(app.buttons["home.newFilm"].firstMatch, timeout: 35)
        tap(app.buttons["picker.openLibrary"].firstMatch, timeout: 20)
        return app
    }

    private func tap(_ button: XCUIElement, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: timeout), file: file, line: line)
        XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: timeout), file: file, line: line)
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: timeout), file: file, line: line)
        button.tap()
    }

    private func pickPhotos(at indices: [Int], scenes: Int, in app: XCUIApplication) {
        let grid = app.otherElements["PXGGridLayout-Group"].firstMatch
        let photos = grid.images.matching(NSPredicate(
            format: "(label BEGINSWITH %@ OR label BEGINSWITH %@) AND NOT (label CONTAINS[c] %@)",
            "사진", "Photo", "Live"
        ))
        XCTAssertTrue(grid.images.firstMatch.waitForExistence(timeout: 65))
        // 앞선 테스트가 저장한 인화·영상이 보관함 위쪽에 쌓이면 일반 사진이 아래로 밀린다.
        // 화면 안에 보이는 일반 사진이 충분해질 때까지 내려 본다.
        let needed = (indices.max() ?? 0) + 1
        var visible: [XCUIElement] { photos.allElementsBoundByIndex.filter { isOnScreen($0, in: app) } }
        for _ in 0..<12 where visible.count < max(needed, 3) { grid.swipeUp() }
        let chosen = visible
        XCTAssertGreaterThanOrEqual(chosen.count, max(needed, 3), "시스템 선택기에 일반 사진이 세 장 이상 필요합니다.")
        for index in indices {
            chosen[index].tap()
        }
        let done = app.buttons.matching(NSPredicate(
            format: "label IN %@", ["추가", "완료", "Add", "Done"]
        )).firstMatch
        tap(done)
        XCTAssertTrue(grid.waitForNonExistence(timeout: 20))
        // 이어서 추가하면 기존 확인 버튼이 먼저 보일 수 있다. 새 장면 수가 반영될 때까지 기다린다.
        let confirm = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "picker.confirm", "\(scenes)개"
        )).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 90))
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 35))
        XCTAssertTrue(confirm.label.contains("\(scenes)개"), confirm.label)
    }

    private func videoIDs() -> Set<String> {
        let videos = PHAsset.fetchAssets(with: .video, options: nil)
        return Set((0..<videos.count).map { videos.object(at: $0).localIdentifier })
    }

    private func savedVideo(since previous: Set<String>) throws -> PHAsset {
        // 사진 앱의 변경이 테스트 프로세스에 반영되는 시점은 저장 완료 표시보다 늦을 수 있다.
        let updated = NSPredicate { _, _ in
            PHAsset.fetchAssets(with: .video, options: nil).count > previous.count
        }
        wait(for: [XCTNSPredicateExpectation(predicate: updated, object: nil)], timeout: 20)
        let additions = videoIDs().subtracting(previous)
        XCTAssertEqual(additions.count, 1)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(additions), options: nil)
        return try XCTUnwrap(assets.firstObject)
    }

    /// 열린 `위치 조정` 화면에서 두 배로 벌리고 왼쪽 위로 민 뒤 `적용`한다. 적용한 화면의 값을 돌려준다.
    private func adjustPhoto(in app: XCUIApplication) throws -> String {
        let canvas = app.descendants(matching: .any)["photoAdjust.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let start = try XCTUnwrap(canvas.value as? String)
        let reset = app.buttons["photoAdjust.reset"].firstMatch
        XCTAssertFalse(reset.isEnabled)
        canvas.pinch(withScale: 2, velocity: 1)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.4)))
        let moved = try XCTUnwrap(canvas.value as? String)
        XCTAssertNotEqual(moved, start)
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        let apply = app.buttons["photoAdjust.apply"].firstMatch
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        tap(apply)
        XCTAssertTrue(canvas.waitForNonExistence(timeout: 8))
        return moved
    }

    private func saveScreenshot(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testResumeEditingKeepsAddedSceneWhenSelectingAnotherPhoto() throws {
        let app = try launchPhotoFilm()
        let confirm = app.buttons["picker.confirm"].firstMatch
        pickPhotos(at: [0, 1], scenes: 2, in: app)
        let title = "Seaside " + String(UUID().uuidString.prefix(6))
        let titleField = app.textFields["picker.title"].firstMatch
        tap(titleField)
        titleField.typeText(title + "\n")
        tap(confirm)
        XCTAssertTrue(app.staticTexts["00:06.0"].firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["timeline.trim"].firstMatch)
        let duration = app.staticTexts["trim.duration"].firstMatch
        XCTAssertTrue(duration.waitForExistence(timeout: 10))
        XCTAssertEqual(duration.label, "00:03.0")
        // 전체 구간을 별도 장면으로 넣어 드래그 오차 없이 원본 2개와 장면 3개를 구별한다.
        tap(app.buttons["trim.add"].firstMatch)
        XCTAssertTrue(app.staticTexts["00:09.0"].firstMatch.waitForExistence(timeout: 10))
        let copy = app.collectionViews.firstMatch.descendants(matching: .any)
            .matching(identifier: "timeline.clip.1").firstMatch
        XCTAssertTrue(copy.wait(for: \.isSelected, toEqual: true, timeout: 8))
        let back = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label IN %@", "BackButton", ["장면 선택", "뒤로", "Back"]
        )).firstMatch
        tap(back)

        let addPhoto = app.buttons["picker.add"].firstMatch
        XCTAssertTrue(addPhoto.waitForExistence(timeout: 10))
        XCTAssertTrue(confirm.label.contains("3개"), confirm.label)
        XCTAssertEqual(titleField.value as? String, title)
        let twice = app.buttons.matching(NSPredicate(
            format: "label == %@ AND value CONTAINS %@", "선택에서 제외", "2개 장면"
        )).firstMatch
        tap(twice)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "장면 2개")).firstMatch.exists)
        let warning = XCTAttachment(screenshot: app.screenshot())
        warning.name = "resume-remove-warning"
        warning.lifetime = .keepAlways
        add(warning)
        tap(alert.buttons["취소"].firstMatch)
        XCTAssertTrue(confirm.label.contains("3개"), confirm.label)
        tap(addPhoto)
        pickPhotos(at: [2], scenes: 4, in: app)
        let resumed = XCTAttachment(screenshot: app.screenshot())
        resumed.name = "resume-three-photos-four-scenes"
        resumed.lifetime = .keepAlways
        add(resumed)
        tap(confirm)
        XCTAssertTrue(app.staticTexts["00:12.0"].firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["timeline.export"].firstMatch)
        let summary = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "클립 4개", "12.0초"
        )).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 8))

        let previous = videoIDs()
        tap(app.buttons["필름 만들기"].firstMatch)
        XCTAssertTrue(app.staticTexts["앱에 영상을 저장했어요"].firstMatch.waitForExistence(timeout: 100))
        tap(app.buttons["내 필름으로"].firstMatch, timeout: 20)
        let poster = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 10))
        XCTAssertTrue(poster.label.contains(title), poster.label)
        XCTAssertTrue(poster.label.contains("클립 4개 · 00:12"), poster.label)
        tap(poster)
        XCTAssertTrue(app.buttons["완성된 영상 재생"].firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["필름 관리"].firstMatch)
        let stats = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "사진 4장", "동영상 0개"
        )).firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout: 8))
        let movie = try savedVideo(since: previous)
        XCTAssertEqual(movie.duration, 12, accuracy: 0.1)
    }

    func testMixedPhotoAndMovieExportKeepsMotionLengthAndFeedShape() throws {
        let app = try launchPhotoFilm()
        let grid = app.otherElements["PXGGridLayout-Group"].firstMatch
        let images = grid.images
        let videos = images.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", "비디오", "동영상", "Video"
        ))
        let photos = images.matching(NSPredicate(
            format: "(label BEGINSWITH %@ OR label BEGINSWITH %@) AND NOT (label CONTAINS[c] %@)",
            "사진", "Photo", "Live"
        ))
        XCTAssertTrue(images.firstMatch.waitForExistence(timeout: 50))
        let movieReady = videos.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10)
        let photosReady = photos.element(boundBy: 1).wait(for: \.isHittable, toEqual: true, timeout: 10)
        try XCTSkipUnless(movieReady && photosReady,
                          "상단에 사진 두 장과 짧은 테스트 영상 한 개를 넣어 주세요.")
        for item in [photos.firstMatch, videos.firstMatch, photos.element(boundBy: 1)] { item.tap() }
        tap(app.buttons.matching(NSPredicate(
            format: "label IN %@", ["추가", "완료", "Add", "Done"]
        )).firstMatch)
        XCTAssertTrue(grid.waitForNonExistence(timeout: 20))
        tap(app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "picker.confirm", "3개"
        )).firstMatch, timeout: 65)

        let total = app.staticTexts.matching(NSPredicate(
            format: "label MATCHES %@ AND identifier != %@", "[0-9]{2}:[0-9]{2}[.][0-9]", "timeline.playhead"
        )).firstMatch
        func duration() throws -> Double {
            XCTAssertTrue(total.waitForExistence(timeout: 15))
            let parts = total.label.split(separator: ":").compactMap { Double($0) }
            return try XCTUnwrap(parts.first) * 60 + XCTUnwrap(parts.last)
        }
        let original = try duration()
        XCTAssertGreaterThan(original, 6)
        tap(app.buttons["timeline.photoPace"].firstMatch)
        tap(app.buttons["pace.seconds.15"].firstMatch)
        let apply = app.buttons["pace.apply"].firstMatch
        tap(apply)
        XCTAssertTrue(apply.waitForNonExistence(timeout: 12))
        XCTAssertEqual(try duration(), original - 3, accuracy: 0.1)
        saveScreenshot("mixed-film-timeline", in: app)
        tap(app.buttons["timeline.export"].firstMatch)
        tap(app.buttons["export.aspect.feed"].firstMatch)
        for (id, title) in [("stamp", "표시 안 함"), ("audio", "무음")] {
            let control = app.buttons["export.\(id)"].firstMatch
            if !control.isHittable { app.scrollViews.firstMatch.swipeUp() }
            tap(control)
            tap(app.buttons[title].firstMatch)
        }
        XCTAssertTrue(app.staticTexts["export.audioHint"].firstMatch.waitForExistence(timeout: 7))
        saveScreenshot("mixed-film-settings", in: app)
        let before = videoIDs()
        let export = app.buttons["필름 만들기"].firstMatch
        if !export.isHittable { app.scrollViews.firstMatch.swipeUp() }
        tap(export)
        XCTAssertTrue(app.staticTexts["사진 앱에 저장했어요"].firstMatch.waitForExistence(timeout: 120))
        let result = try savedVideo(since: before)
        XCTAssertEqual(result.duration, original - 3, accuracy: 0.1)
        XCTAssertEqual(result.pixelWidth * 5, result.pixelHeight * 4)
        saveScreenshot("mixed-film-result", in: app)
    }

    func testThreeStillPhotosPreviewCancelApplyRestoreAndExportPace() throws {
        let app = try launchPhotoFilm()
        pickPhotos(at: [0, 1, 2], scenes: 3, in: app)
        tap(app.buttons["picker.confirm"].firstMatch, timeout: 30)
        let pace = app.buttons["timeline.photoPace"].firstMatch
        let apply = app.buttons["pace.apply"].firstMatch

        func checkTimeline(_ clock: String) {
            XCTAssertTrue(apply.waitForNonExistence(timeout: 12))
            let total = app.staticTexts.matching(NSPredicate(
                format: "label == %@ AND identifier != %@", clock, "timeline.playhead"
            )).firstMatch
            XCTAssertTrue(total.waitForExistence(timeout: 25), "타임라인 전체 길이 \(clock)")
        }

        func checkPreview(_ current: String, _ next: String) {
            let total = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ AND label LIKE %@", "pace.total", "*\(current)*\(next)*"
            )).firstMatch
            XCTAssertTrue(total.waitForExistence(timeout: 10), "\(current)에서 \(next)로 변경")
            XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        }

        checkTimeline("00:09.0")
        tap(pace)
        XCTAssertTrue(apply.waitForExistence(timeout: 12))
        XCTAssertFalse(apply.isEnabled)
        for option in [5, 10, 15, 20, 30] {
            XCTAssertTrue(app.buttons["pace.seconds.\(option)"].firstMatch.waitForExistence(timeout: 6))
        }
        let one = app.buttons["pace.seconds.10"].firstMatch
        tap(one)
        checkPreview("9.0초", "3.0초")
        saveScreenshot("photo-pace-candidate", in: app)
        tap(app.buttons["pace.cancel"].firstMatch)
        checkTimeline("00:09.0")

        tap(pace)
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertFalse(apply.isEnabled)
        XCTAssertFalse(app.buttons["pace.restore"].exists)
        tap(one)
        checkPreview("9.0초", "3.0초")
        tap(apply)
        checkTimeline("00:03.0")

        let back = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label IN %@", "BackButton", ["장면 선택", "뒤로", "Back"]
        )).firstMatch
        tap(back)
        tap(app.buttons["picker.confirm"].firstMatch, timeout: 30)
        checkTimeline("00:03.0")
        tap(pace)
        let restore = app.buttons["pace.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        if !restore.isHittable { app.scrollViews.firstMatch.swipeUp() }
        tap(restore)
        checkPreview("3.0초", "9.0초")
        saveScreenshot("photo-pace-restore", in: app)
        tap(apply)
        checkTimeline("00:09.0")

        tap(pace)
        tap(app.buttons["pace.seconds.15"].firstMatch)
        checkPreview("9.0초", "4.5초")
        tap(apply)
        checkTimeline("00:04.5")
        saveScreenshot("photo-pace-timeline", in: app)
        tap(app.buttons["timeline.export"].firstMatch)
        let summary = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "클립 3개", "4.5초"
        )).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15))

        let previous = videoIDs()
        tap(app.buttons["필름 만들기"].firstMatch, timeout: 20)
        XCTAssertTrue(app.staticTexts["앱에 영상을 저장했어요"].firstMatch.waitForExistence(timeout: 120))
        XCTAssertTrue(app.staticTexts["사진 앱에 저장했어요"].firstMatch.waitForExistence(timeout: 20))
        let preciseClock = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "00:04.5")).firstMatch
        XCTAssertTrue(preciseClock.waitForExistence(timeout: 8))
        saveScreenshot("photo-pace-result", in: app)
        let movie = try savedVideo(since: previous)
        XCTAssertEqual(movie.duration, 4.5, accuracy: 0.1)
        tap(app.buttons["내 필름으로"].firstMatch, timeout: 20)
        let latest = app.buttons["home.latestFilm"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        XCTAssertTrue(latest.wait(for: \.label, toEqual: "ChalNa, 클립 3개 · 00:04.5", timeout: 8), latest.label)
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
