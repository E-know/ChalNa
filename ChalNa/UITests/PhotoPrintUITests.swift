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
        let window = app.windows.firstMatch.frame
        let visible = window.inset(by: UIEdgeInsets(top: 170, left: 0, bottom: 110, right: 0))
        return visible.contains(CGPoint(x: photo.frame.midX, y: photo.frame.midY))
    }

    /// 앞선 테스트가 저장한 인화가 보관함 위쪽에 쌓이면 Live Photo가 화면 아래로 밀린다. 찾을 때까지 내려 본다.
    private func pick(_ photo: XCUIElement, in app: XCUIApplication) {
        let grid = app.otherElements["PXGGridLayout-Group"].firstMatch
        for _ in 0..<30 where !isOnScreen(photo, in: app) { grid.swipeUp() }
        XCTAssertTrue(isOnScreen(photo, in: app))
        photo.tap()
    }

    /// iOS 선택기의 `추가`를 누른다. 기기 언어(한국어)로 나오고, 버전에 따라 `완료`다.
    private func finishPicking(in app: XCUIApplication) {
        tap(app.buttons.matching(NSPredicate(format: "label IN %@", ["추가", "완료", "Add", "Done"])).firstMatch)
    }

    /// 선택기의 `추가` → 사진 확인 → `이 사진으로 만들기`. 사진을 모두 읽어야 만들기를 누를 수 있다.
    private func confirmPicker(in app: XCUIApplication) {
        finishPicking(in: app)
        let make = app.buttons["photoPick.make"].firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 8))
        XCTAssertTrue(make.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        make.tap()
        XCTAssertTrue(app.buttons["filmStill.save"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["filmStill.timeline"].exists)
    }

    /// 홈에서 라이브 포토카드를 눌러 iOS 사진 선택기를 연다. 전체 화면이고 읽기 권한을 묻지 않는다.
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
        XCTAssertFalse(app.buttons["photoPick.make"].exists)
        dismissPrivateAccessNotice(in: app)
        assertPickerCoversTheStatusBar(in: app)
        return photos
    }

    /// 보관함을 지정한 선택기는 처음 한 번 `사진에 비공개 접근` 안내를 띄울 수 있다(권한 요청이 아니다).
    private func dismissPrivateAccessNotice(in app: XCUIApplication) {
        let ok = app.buttons.matching(NSPredicate(format: "label IN %@", ["확인", "OK", "了解"])).firstMatch
        if ok.waitForExistence(timeout: 2) { ok.tap() }
        XCTAssertTrue(ok.waitForNonExistence(timeout: 4))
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

    /// 라이브 포토카드는 iOS 사진 선택기로 시작한다. 전체 화면이고 사진 앱 읽기 권한을 묻지 않으며,
    /// 선택기의 취소를 누르면 홈으로 돌아간다.
    func testSystemPickerOpensFullScreenAndCancelReturnsHome() throws {
        let app = XCUIApplication()
        _ = try openPicker(in: app)
        saveScreenshot("photo-pick-system", in: app)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
                       "사진 고르기는 읽기 권한을 묻지 않는다")
        tap(app.buttons.matching(NSPredicate(format: "label IN %@", ["취소", "Cancel"])).firstMatch)
        let open = app.buttons["home.printPhotos"].firstMatch
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // 다시 열어도 같은 전체 화면이다.
        open.tap()
        XCTAssertTrue(app.otherElements["PXGGridLayout-Group"].firstMatch.images.firstMatch.waitForExistence(timeout: 10))
        assertPickerCoversTheStatusBar(in: app)
    }

    /// 한 장만 고르면 확인 화면이 모자란 장수를 알리고 `사진 추가`로 채운다. 3장이면 `한 장 더`가 되고,
    /// `다시 고르기`는 고른 사진을 미리 고른 채 iOS 선택기를 열어 네 번째를 더할 수 있다.
    /// 4장을 고르면 네 칸 카드가 되고, 4장일 때는 빼기만, 3장일 때는 추가만 있다.
    func testCheckAsksForMissingPhotosAndFourPhotosMakeAFourCellCard() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let photos = try openPicker(in: app)
        pick(photos.element(boundBy: 0), in: app)
        finishPicking(in: app)

        let make = app.buttons["photoPick.make"].firstMatch
        let add = app.buttons["photoPick.add"].firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 8))
        XCTAssertEqual(make.label, "2장 더 골라 주세요")
        XCTAssertFalse(make.isEnabled)
        XCTAssertEqual(add.label, "사진 추가")
        XCTAssertTrue(app.buttons["photoPick.close"].firstMatch.isHittable)
        saveScreenshot("photo-confirm-one", in: app)

        // 사진 추가는 모자란 두 장까지 고른다.
        tap(add)
        let more = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(more.firstMatch.waitForExistence(timeout: 10))
        assertPickerCoversTheStatusBar(in: app)
        for index in [1, 2] { pick(more.element(boundBy: index), in: app) }
        finishPicking(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["photoPick.tile.2"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(add.wait(for: \.label, toEqual: "한 장 더 넣기", timeout: 6), add.label)
        XCTAssertTrue(make.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        XCTAssertEqual(make.label, "이 사진으로 만들기")

        // 다시 고르기: 고른 세 장이 미리 골라져 있다. 네 번째를 더하면 고른 순서 끝에 놓인다.
        tap(app.buttons["photoPick.again"].firstMatch)
        XCTAssertTrue(more.firstMatch.waitForExistence(timeout: 10))
        pick(more.element(boundBy: 3), in: app)
        finishPicking(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["photoPick.tile.3"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(add.exists)
        saveScreenshot("photo-confirm-four", in: app)
        XCTAssertTrue(make.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        make.tap()
        XCTAssertTrue(app.buttons["filmStill.save"].firstMatch.waitForExistence(timeout: 15))

        XCTAssertTrue(app.buttons["photoPrint.cell.3"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["photoPrint.cell.4"].exists)
        // 사진 인화의 예전 모드(한 장·따로 저장·이어 보기)는 없다.
        for id in ["filmStill.single", "filmStill.strip", "filmStill.series", "filmStill.panorama"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        XCTAssertFalse(app.buttons["photoPrint.add"].exists)
        let remove = app.buttons["photoPrint.remove"].firstMatch
        if !remove.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(remove.isHittable)
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        saveScreenshot("photocard-four", in: app)
        tap(app.buttons["filmStill.layout"].firstMatch)
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "photoPrint.layout."))
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(candidates.count, 2)
        saveScreenshot("photocard-four-layouts", in: app)
        tap(app.buttons["filmStill.scene"].firstMatch)
        tap(remove)
        XCTAssertTrue(app.buttons["photoPrint.cell.3"].firstMatch.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["photoPrint.add"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(remove.exists)
        tap(app.buttons["filmStill.close"].firstMatch)
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 8))
    }

    /// 저장하거나 공유하면 만든 카드와 `완성되었습니다`가 담긴 완성 알림이 뜬다. `홈으로`를 누르면 홈으로 돌아간다.
    /// 영상 카드는 저장·공유를 누른 뒤에 영상을 만들므로 그만큼 기다린다.
    private func assertDoneAlert(in app: XCUIApplication, screenshot: String, goHome: Bool = true,
                                 message: String? = nil,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let done = app.descendants(matching: .any)["photocard.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 120), file: file, line: line)
        XCTAssertTrue(app.staticTexts["완성되었습니다"].firstMatch.exists, file: file, line: line)
        if let message {
            XCTAssertTrue(app.staticTexts[message].firstMatch.exists, message, file: file, line: line)
        }
        XCTAssertTrue(app.descendants(matching: .any)
                        .matching(NSPredicate(format: "label == %@", "완성한 라이브 포토카드")).firstMatch.exists,
                      file: file, line: line)
        let home = app.buttons["photocard.home"].firstMatch
        XCTAssertTrue(home.wait(for: \.isHittable, toEqual: true, timeout: 6), file: file, line: line)
        saveScreenshot(screenshot, in: app)
        guard goHome else { return }
        home.tap()
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 8),
                      file: file, line: line)
        // 만든 카드는 홈의 `라이브 포토카드` 줄 맨 앞에 보이고, 누르면 크게 열린다.
        let card = app.buttons["home.photocard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), file: file, line: line)
        saveScreenshot(screenshot + "-home", in: app)
        card.tap()
        let close = app.buttons["photocardViewer.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(app.descendants(matching: .any)
                        .matching(NSPredicate(format: "label == %@", "완성한 라이브 포토카드")).firstMatch.exists,
                      file: file, line: line)
        saveScreenshot(screenshot + "-viewer", in: app)
        close.tap()
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 8),
                      file: file, line: line)
    }

    func testPaletteAndTitleSurviveOnAFeedCard() throws {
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

        let before = savedStills()
        tap(save)
        assertDoneAlert(in: app, screenshot: "photocard-done-still")
        let arrived = NSPredicate { [self] _, _ in savedStills().count > before.count }
        wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 15)
        XCTAssertEqual(savedStills().filter { before[$0.key] == nil }.values.sorted(), ["ChalNa.jpg"])
    }

    func testPaletteUsesTwoRowsForLargeTypeAndLocalizedTitle() throws {
        let app = XCUIApplication()
        for (language, label) in [("ja", "パレット"), ("en", "Palette")] {
            try selectPhotos(3, in: app, language: language, largeType: true)
            tap(app.buttons["filmStill.cover"].firstMatch)
            let palette = app.buttons["filmStill.cover.palette"].firstMatch
            let ink = app.buttons["filmStill.cover.ink"].firstMatch
            XCTAssertTrue(palette.waitForExistence(timeout: 8))
            XCTAssertEqual(palette.label, label)
            XCTAssertGreaterThan(palette.frame.minY, ink.frame.midY)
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

    /// 네 장 카드의 사진 탭 버튼 줄(교체·빼기·위치 조정)이 영어·일본어 큰 글자에서 줄을 바꿔도 손이 닿고,
    /// 위치 조정 화면의 적용·초기화도 손이 닿는다.
    func testFourPhotoButtonsAndAdjustReadWellInEnglishAndJapaneseWithLargeType() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        for (language, replace, remove, adjustLabel, applyLabel) in [
            ("en", "Replace", "Remove", "Adjust position", "Apply"), ("ja", "変更", "外す", "位置を調整", "適用"),
        ] {
            try selectPhotos(4, in: app, language: language, largeType: true)
            let save = app.buttons["filmStill.save"].firstMatch
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            for (id, label) in [("photoPrint.replace", replace), ("photoPrint.remove", remove),
                                ("photoPrint.adjust", adjustLabel)] {
                let button = app.buttons[id].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 6), id)
                XCTAssertEqual(button.label, label)
                if !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
                XCTAssertTrue(button.isHittable, id)
            }
            saveScreenshot("photocard-four-buttons-large-\(language)", in: app)
            tap(app.buttons["photoPrint.adjust"].firstMatch)
            let apply = app.buttons["photoAdjust.apply"].firstMatch
            XCTAssertTrue(apply.waitForExistence(timeout: 8))
            XCTAssertTrue(app.navigationBars[adjustLabel].firstMatch.exists)
            XCTAssertEqual(apply.label, applyLabel)
            XCTAssertTrue(apply.isHittable && app.buttons["photoAdjust.reset"].firstMatch.isHittable)
            saveScreenshot("photo-adjust-large-\(language)", in: app)
            tap(app.buttons["photoAdjust.cancel"].firstMatch)
            XCTAssertTrue(apply.waitForNonExistence(timeout: 8))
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

    /// Live Photo 두 장과 일반 사진 한 장을 Live, 일반, Live 순서로 고른다. 칩 없이 곧바로 Live Photo 칸만 영상으로
    /// 움직인다. 일반 사진 칸은 멈춰 있고 안내 문구에 번호가 나온다(멈춤은 `MotionPrintRendererTests` 가 픽셀로 확인한다).
    /// 시뮬레이터 보관함에 Live Photo가 없으면 건너뛴다(대표 JPEG와 쌍 MOV를 `simctl addmedia`로 넣는다).
    func testLivePhotosMoveAndPlainPhotoStaysStillInTheStrip() throws {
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
        // 라이브 포토카드에는 움직임 칩이 없다. 완성 영상을 미리 만들지 않고, 칸마다 Live Photo 영상을 반복 재생한다.
        XCTAssertTrue(app.buttons["photoPrint.cell.0"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["filmStill.motion"].exists)
        let share = app.buttons["filmStill.share"].firstMatch
        let progress = app.descendants(matching: .any)["filmStill.motionProgress"].firstMatch
        XCTAssertTrue(share.wait(for: \.label, toEqual: "영상 공유", timeout: 10), share.label)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        // Studio 시뮬레이터의 Live Photo 두 장은 3.0초다. 칸마다 3초로 돌고(2.5초로 줄이지 않는다),
        // 최소공배수 3초를 5초 이상이 되도록 두 번 넣어 6초다. 영상을 만들기 전에 저장될 길이를 보인다.
        let length = app.descendants(matching: .any)["filmStill.motionLength"].firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 10))
        XCTAssertTrue(length.label.contains("6초"), length.label)
        let still = app.staticTexts["filmStill.stillPhotos"].firstMatch
        XCTAssertTrue(still.exists)
        XCTAssertTrue(still.label.contains("2번") && still.label.contains("멈춰"), still.label)
        // Live Photo 칸(1·3번)은 화면이 바뀌고 일반 사진 칸(2번)은 그대로다.
        let cells = (0..<3).map { app.buttons["photoPrint.cell.\($0)"].firstMatch.frame }
        let changes = cellChanges(cells, in: app)
        XCTAssertGreaterThan(changes[0], 1.5, "\(changes)")
        XCTAssertGreaterThan(changes[2], 1.5, "\(changes)")
        XCTAssertLessThan(changes[1], 0.5, "\(changes)")
        XCTAssertFalse(progress.exists, "편집하는 동안에는 완성 영상을 만들지 않는다")
        saveScreenshot("motion-strip", in: app)

        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.label, toEqual: "영상 저장", timeout: 10), save.label)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        let before = savedVideos()
        tap(save)
        // 저장을 누른 뒤에 영상을 만든다.
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        saveScreenshot("motion-exporting", in: app)
        // 완성 알림은 저장한 영상을 반복 재생한다. 편집기를 닫지 않고 둔다(아래 참고).
        assertDoneAlert(in: app, screenshot: "photocard-done-motion", goHome: false)
        // 사진 앱의 변경은 저장 완료 표시보다 늦게 테스트 프로세스에 반영될 수 있다.
        let arrived = NSPredicate { [self] _, _ in savedVideos().count >= before.count + 1 }
        wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 20)
        let added = savedVideos().filter { before[$0.key] == nil }
        XCTAssertEqual(added.values.sorted(), ["ChalNa.mp4"])
        // `홈으로`를 누르지 않는다. 편집기가 닫히지 않아 앱이 종료돼도 임시 영상이 남고, 호스트에서 검사 도구를 돌릴 수 있다.
    }

    /// 공유를 누르면 그때 영상을 만들고 공유 화면을 띄운다. 보내지 않고 닫으면 편집기에 남고,
    /// 다시 누르면 만든 영상을 바로 공유한다. 공유 화면에서 `비디오 저장`으로 보내면 완성 알림이 뜬다.
    func testShareMakesTheVideoAndSendingShowsTheDoneAlert() throws {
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
        let onScreenPlain = plain.allElementsBoundByIndex.first { isOnScreen($0, in: app) }
        pick(try XCTUnwrap(onScreenPlain, "Live Photo 근처에 일반 사진이 없습니다."), in: app)
        pick(live.element(boundBy: 1), in: app)
        confirmPicker(in: app)

        let share = app.buttons["filmStill.share"].firstMatch
        let progress = app.descendants(matching: .any)["filmStill.motionProgress"].firstMatch
        XCTAssertTrue(share.wait(for: \.label, toEqual: "영상 공유", timeout: 10), share.label)
        tap(share, timeout: 30)
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        // 공유 화면의 동작은 셀이다(`actionGroupCell`).
        let saveVideo = app.cells.matching(NSPredicate(format: "label IN %@", ["비디오 저장", "Save Video"])).firstMatch
        if !saveVideo.waitForExistence(timeout: 120) {
            add(XCTAttachment(string: app.debugDescription))
            XCTFail("공유 화면이 뜨지 않았다")
        }
        XCTAssertFalse(app.descendants(matching: .any)["photocard.done"].exists)
        saveScreenshot("photocard-share-sheet", in: app)

        // 보내지 않고 닫는다. 알림 없이 편집기에 남는다.
        // iOS 26 은 공유 버튼에서 펼쳐지는 팝오버라 닫기 버튼이 없고 바깥을 눌러 닫는다.
        let close = app.buttons["header.closeButton"].firstMatch
        if close.exists, close.isHittable {
            close.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        }
        XCTAssertTrue(saveVideo.waitForNonExistence(timeout: 10))
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["photocard.done"].exists)

        // 다시 누르면 만든 영상을 바로 공유한다. `비디오 저장`으로 보내면 완성 알림이 뜬다.
        let before = savedVideos()
        tap(share)
        XCTAssertTrue(saveVideo.waitForExistence(timeout: 15))
        XCTAssertFalse(progress.exists)
        saveVideo.tap()
        assertDoneAlert(in: app, screenshot: "photocard-done-shared", message: "영상을 공유했어요")
        let arrived = NSPredicate { [self] _, _ in savedVideos().count >= before.count + 1 }
        wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 20)
        XCTAssertEqual(savedVideos().filter { before[$0.key] == nil }.values.sorted(), ["ChalNa.mp4"])
    }

    /// 칸마다 화면이 얼마나 바뀌는지(0~255 평균 차이). 0.6초 간격으로 세 번 찍어 가장 큰 차이를 본다.
    /// 칸 테두리(고른 칸의 강조선)를 피해 안쪽만 본다.
    private func cellChanges(_ cells: [CGRect], in app: XCUIApplication) -> [Double] {
        let window = app.windows.firstMatch.frame
        var shots: [CGImage] = []
        for index in 0..<3 {
            if index > 0 { Thread.sleep(forTimeInterval: 0.6) }
            if let image = app.screenshot().image.cgImage { shots.append(image) }
        }
        guard let first = shots.first else { return cells.map { _ in 0 } }
        let scale = CGFloat(first.width) / window.width
        return cells.map { cell in
            let inner = cell.insetBy(dx: 8, dy: 8)
            let rect = CGRect(x: (inner.minX - window.minX) * scale, y: (inner.minY - window.minY) * scale,
                              width: inner.width * scale, height: inner.height * scale)
            let samples = shots.map { Self.thumbnail($0, rect: rect) }
            return samples.dropFirst().map { sample in
                zip(samples[0], sample).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(1, sample.count))
            }.max() ?? 0
        }
    }

    private static func thumbnail(_ image: CGImage, rect: CGRect) -> [UInt8] {
        let side = 24
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        guard let crop = image.cropping(to: rect.integral),
              let context = CGContext(data: &rgba, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        context.interpolationQuality = .medium
        context.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        return rgba.enumerated().filter { $0.offset % 4 != 3 }.map(\.element)
    }

    /// 라이브 포토카드의 표지는 먹지로 시작하고 `없음`이 없다. `색 고르기`는 iOS 색 선택기를 띄우고,
    /// 고른 색이 카드 종이에 바로 칠해진다. 선택기를 닫아도 그 색이 남고 저장할 수 있다.
    func testCoverStartsWithInkAndPickedColorPaintsThePaper() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        tap(app.buttons["filmStill.cover"].firstMatch)
        let ink = app.buttons["filmStill.cover.ink"].firstMatch
        XCTAssertTrue(ink.waitForExistence(timeout: 8))
        XCTAssertTrue(ink.isSelected)
        XCTAssertFalse(app.buttons["filmStill.cover.none"].exists)
        XCTAssertFalse(app.buttons["filmStill.paper.white"].exists)
        let preview = app.otherElements["filmStill.strip"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["filmStill.save"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        let dark = paperColor(of: preview, in: app)
        XCTAssertLessThan(dark.max() ?? 255, 60, "먹지: \(dark)")

        let custom = app.buttons["filmStill.cover.custom"].firstMatch
        XCTAssertEqual(custom.label, "색 고르기")
        tap(custom)
        XCTAssertTrue(custom.wait(for: \.isSelected, toEqual: true, timeout: 6))
        // 슬라이더 화면의 16진수 칸에 색을 넣는다(#1A2659, 남색).
        let sliders = app.buttons.matching(NSPredicate(format: "label IN %@", ["슬라이더", "Sliders"])).firstMatch
        if !sliders.waitForExistence(timeout: 10) {
            add(XCTAttachment(string: app.debugDescription))
            XCTFail("색 선택기가 뜨지 않았다")
        }
        saveScreenshot("cover-color-picker", in: app)
        sliders.tap()
        // 처음에는 앱의 강조색(#913A2C)이 골라져 있다. 16진수 칸은 이름 없이 값만 있다.
        let hex = app.textFields.matching(NSPredicate(format: "value == '913A2C'")).firstMatch
        if !hex.waitForExistence(timeout: 5) {
            add(XCTAttachment(string: app.debugDescription))
            XCTFail("16진수 칸이 없다")
        }
        hex.tap()
        hex.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "1A2659\n")
        var painted = paperColor(of: preview, in: app)
        for _ in 0..<30 where !(abs(painted[0] - 26) <= 14 && abs(painted[1] - 38) <= 14 && abs(painted[2] - 89) <= 14) {
            Thread.sleep(forTimeInterval: 0.5)
            painted = paperColor(of: preview, in: app)
        }
        XCTAssertTrue(abs(painted[0] - 26) <= 14 && abs(painted[1] - 38) <= 14 && abs(painted[2] - 89) <= 14,
                      "남색: \(painted)")
        saveScreenshot("cover-color-navy", in: app)

        // 선택기를 닫아도 고른 색이 남는다.
        let close = app.buttons.matching(NSPredicate(format: "label IN %@ AND identifier != %@",
                                                     ["닫기", "Close"], "filmStill.close")).firstMatch
        if close.exists, close.isHittable {
            close.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        }
        XCTAssertTrue(sliders.waitForNonExistence(timeout: 8))
        XCTAssertTrue(custom.isSelected)
        let kept = paperColor(of: preview, in: app)
        XCTAssertTrue(abs(kept[0] - 26) <= 14 && abs(kept[2] - 89) <= 14, "\(kept)")
        let save = app.buttons["filmStill.save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        let title = app.textFields["filmStill.coverTitle"].firstMatch
        tap(title)
        title.typeText("Jeju\n")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        saveScreenshot("cover-custom-title", in: app)
    }

    /// 카드 왼쪽 여백 위쪽(종이)의 sRGB 색. 색 선택기가 아래 절반을 덮어도 보이는 자리다.
    private func paperColor(of preview: XCUIElement, in app: XCUIApplication) -> [Int] {
        let frame = preview.frame
        let window = app.windows.firstMatch.frame
        guard let shot = XCUIScreen.main.screenshot().image.cgImage else { return [255, 255, 255] }
        let scale = CGFloat(shot.width) / window.width
        let point = CGRect(x: frame.minX + frame.width * 0.022 - 1, y: frame.minY + frame.height * 0.1 - 1,
                           width: 2, height: 2)
        let rect = CGRect(x: (point.minX - window.minX) * scale, y: (point.minY - window.minY) * scale,
                          width: point.width * scale, height: point.height * scale)
        let sample = Self.thumbnail(shot, rect: rect)
        guard sample.count >= 3 else { return [255, 255, 255] }
        return (0..<3).map { channel in
            let values = stride(from: channel, to: sample.count, by: 3).map { Int(sample[$0]) }
            return values.reduce(0, +) / max(1, values.count)
        }
    }

    /// 사진 확인에서 Live Photo는 쌍 영상을 재생하고 일반 사진은 `사진`으로 보인다.
    /// `바꾸기`는 그 자리의 사진만 바꾸고, `한 장 더`로 네 번째 사진을 넣을 수 있다.
    /// 확인 화면에서 미리 읽은 영상은 편집기에서 다시 읽지 않고, 칩 없이 곧바로 영상으로 만든다.
    func testConfirmPlaysLivePhotosAndReplacesOnePhoto() throws {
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
        let onScreenPlain = plain.allElementsBoundByIndex.filter { isOnScreen($0, in: app) }
        XCTAssertGreaterThanOrEqual(onScreenPlain.count, 2, "Live Photo 근처에 일반 사진이 두 장 필요합니다.")
        pick(onScreenPlain[0], in: app)
        pick(live.element(boundBy: 1), in: app)
        finishPicking(in: app)

        let tiles = (0..<3).map { app.descendants(matching: .any)["photoPick.tile.\($0)"].firstMatch }
        for index in [0, 2] {
            let playing = NSPredicate { _, _ in (tiles[index].value as? String) == "Live Photo, 영상 재생 중" }
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: playing, object: nil)],
                                            timeout: 30),
                           .completed, "\(index): \(String(describing: tiles[index].value))")
        }
        XCTAssertEqual(tiles[1].value as? String, "사진")
        let summary = app.staticTexts["photoPick.summary"].firstMatch
        XCTAssertTrue(summary.label.contains("2장") && summary.label.contains("1장"), summary.label)
        XCTAssertTrue(app.buttons["photoPick.add"].firstMatch.exists)
        saveScreenshot("photo-confirm-live", in: app)

        // 두 번째(일반 사진)를 다른 일반 사진으로 바꾼다. 자리와 나머지 영상은 그대로다.
        tap(app.buttons["photoPick.replace.1"].firstMatch)
        let sheet = app.otherElements["PXGGridLayout-Group"].firstMatch.images
        XCTAssertTrue(sheet.firstMatch.waitForExistence(timeout: 10))
        let choices = sheet.matching(NSPredicate(format: "NOT (label CONTAINS[c] %@)", "Live"))
        let firstPlainLabel = onScreenPlain[0].label
        let other = choices.allElementsBoundByIndex.first { $0.isHittable && $0.label != firstPlainLabel }
            ?? choices.element(boundBy: 1)
        other.tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["추가", "완료", "Add", "Done"])).firstMatch
        if done.waitForExistence(timeout: 2), done.isEnabled { done.tap() }
        XCTAssertTrue(app.buttons["photoPick.make"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertEqual(tiles[1].value as? String, "사진")
        XCTAssertEqual(tiles[0].value as? String, "Live Photo, 영상 재생 중")
        XCTAssertFalse(app.descendants(matching: .any)["photoPick.tile.3"].exists)

        // 한 장 더 넣고 `다시 고르기`에서 그 사진을 다시 풀어 세 장으로 만든다.
        tap(app.buttons["photoPick.add"].firstMatch)
        XCTAssertTrue(sheet.firstMatch.waitForExistence(timeout: 10))
        let fourth = choices.allElementsBoundByIndex.last { $0.isHittable } ?? choices.element(boundBy: 2)
        let fourthFrame = fourth.frame
        fourth.tap()
        if done.waitForExistence(timeout: 2), done.isEnabled { done.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["photoPick.tile.3"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["photoPick.add"].exists)
        tap(app.buttons["photoPick.again"].firstMatch)
        XCTAssertTrue(sheet.firstMatch.waitForExistence(timeout: 10))
        // 같은 격자가 같은 자리로 열린다. 그 자리의 사진을 다시 눌러 선택을 푼다.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: fourthFrame.midX, dy: fourthFrame.midY)).tap()
        confirmPicker(in: app)

        // 미리 읽은 쌍 영상으로 곧바로 만든다. 켜는 칩이 없다.
        XCTAssertFalse(app.descendants(matching: .any)["filmStill.motion"].exists)
        let share = app.buttons["filmStill.share"].firstMatch
        XCTAssertTrue(share.wait(for: \.label, toEqual: "영상 공유", timeout: 10), share.label)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 60))
        tap(app.buttons["filmStill.close"].firstMatch)
        XCTAssertTrue(app.buttons["home.printPhotos"].firstMatch.waitForExistence(timeout: 8))
    }

    /// 영어·일본어 가장 큰 글자에서도 확인 화면의 모자란 장수 안내·사진 추가·만들기·바꾸기에 닿는다.
    func testPickAndConfirmReadWellInEnglishAndJapaneseWithLargeType() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let expected = [
            "en": ("1 more", "Add photo", "Make with these photos"),
            "ja": ("あと1枚", "写真を追加", "この写真で作る"),
        ]
        for language in ["en", "ja"] {
            let photos = try openPicker(in: app, language: language, largeType: true)
            for index in 0..<2 { pick(photos.element(boundBy: index), in: app) }
            finishPicking(in: app)
            let (more, addLabel, makeLabel) = try XCTUnwrap(expected[language])
            let make = app.buttons["photoPick.make"].firstMatch
            let add = app.buttons["photoPick.add"].firstMatch
            XCTAssertTrue(make.waitForExistence(timeout: 8))
            XCTAssertTrue(make.label.contains(more), make.label)
            XCTAssertTrue(make.isHittable && app.buttons["photoPick.close"].firstMatch.isHittable)
            XCTAssertEqual(add.label, addLabel)
            saveScreenshot("photo-confirm-short-large-\(language)", in: app)
            if !add.isHittable { app.scrollViews.firstMatch.swipeUp() }
            tap(add)
            let more2 = app.otherElements["PXGGridLayout-Group"].firstMatch.images
            XCTAssertTrue(more2.firstMatch.waitForExistence(timeout: 10))
            pick(more2.element(boundBy: 2), in: app)
            finishPicking(in: app)
            XCTAssertTrue(make.wait(for: \.isEnabled, toEqual: true, timeout: 30))
            XCTAssertEqual(make.label, makeLabel)
            XCTAssertTrue(make.isHittable && app.buttons["photoPick.again"].firstMatch.isHittable)
            saveScreenshot("photo-confirm-large-\(language)", in: app)
            let replace = app.buttons["photoPick.replace.0"].firstMatch
            if !replace.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(replace.isHittable)
            app.terminate()
        }
    }

    /// Live Photo 칸의 `길이 조절`을 열어 끝점을 당기고 `완료`하면 그 구간으로 영상을 다시 만들고 버튼 값이 초로 바뀐다.
    /// 일반 사진을 고르면 버튼이 없다. 한국어와 일본어에서 화면을 찍는다. 큰 글자의 확인 화면은
    /// `testPickAndConfirmReadWellInEnglishAndJapaneseWithLargeType` 이 본다.
    func testLivePhotoTrimShortensTheMovingPrintLoop() throws {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue)
        try XCTSkipUnless(PHAsset.fetchAssets(with: .image, options: options).count >= 2,
                          "Live Photo 두 장을 넣은 시뮬레이터에서만 실행합니다.")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        for (language, largeType) in [("ko", false), ("ja", false)] {
            let photos = try openPicker(in: app, language: language, largeType: largeType)
            let live = photos.matching(NSPredicate(format: "label CONTAINS[c] %@", "Live"))
            let plain = photos.matching(NSPredicate(format: "NOT (label CONTAINS[c] %@)", "Live"))
            pick(live.element(boundBy: 0), in: app)
            let onScreenPlain = plain.allElementsBoundByIndex.first { isOnScreen($0, in: app) }
            pick(try XCTUnwrap(onScreenPlain, "Live Photo 근처에 일반 사진이 없습니다."), in: app)
            pick(live.element(boundBy: 1), in: app)
            confirmPicker(in: app)

            let trim = app.buttons["photoPrint.trim"].firstMatch
            tap(app.buttons["photoPrint.slot.1"].firstMatch)
            XCTAssertTrue(trim.waitForNonExistence(timeout: 6), "일반 사진에는 길이 조절이 없다")
            tap(app.buttons["photoPrint.slot.0"].firstMatch)
            XCTAssertTrue(trim.waitForExistence(timeout: 6))
            let whole = trim.value as? String
            if !trim.isHittable { app.scrollViews.firstMatch.swipeUp() }
            tap(trim, timeout: 30)

            let elements = app.descendants(matching: .any)
            let start = elements.matching(identifier: "trim.start").firstMatch
            let end = elements.matching(identifier: "trim.end").firstMatch
            let done = app.buttons["trim.done"].firstMatch
            let duration = app.staticTexts["trim.duration"].firstMatch
            XCTAssertTrue(end.waitForExistence(timeout: 20))
            XCTAssertTrue(done.isHittable && app.buttons["trim.cancel"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["trim.play"].firstMatch.isHittable)
            let full = duration.label
            saveScreenshot("live-trim-open-\(language)", in: app)
            let distance = (end.frame.midX - start.frame.midX) * 0.3
            let point = end.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            point.press(forDuration: 0.15, thenDragTo: point.withOffset(CGVector(dx: -distance, dy: 0)))
            XCTAssertNotEqual(duration.label, full)
            let reset = app.buttons["trim.reset"].firstMatch
            if !reset.isHittable { app.swipeUp() }
            XCTAssertTrue(reset.isHittable)
            saveScreenshot("live-trim-moved-\(language)", in: app)
            tap(done)
            XCTAssertTrue(done.waitForNonExistence(timeout: 8))

            XCTAssertTrue(trim.waitForExistence(timeout: 6))
            XCTAssertNotEqual(trim.value as? String, whole)
            XCTAssertFalse(app.descendants(matching: .any)["filmStill.motion"].exists)
            let share = app.buttons["filmStill.share"].firstMatch
            XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 60))
            saveScreenshot("live-trim-applied-\(language)", in: app)
            app.terminate()
        }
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

        // 세 장에서는 빼기가 없다. 더하면 네 컷, 빼면 다시 세 컷.
        XCTAssertFalse(app.buttons["photoPrint.remove"].exists)
        tap(app.buttons["photoPrint.add"].firstMatch)
        try pickInEditor(app, index: 4)
        XCTAssertTrue(app.buttons["photoPrint.slot.3"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["photoPrint.add"].exists)
        tap(app.buttons["photoPrint.slot.1"].firstMatch)
        tap(app.buttons["photoPrint.remove"].firstMatch)
        XCTAssertTrue(app.buttons["photoPrint.slot.3"].firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["photoPrint.add"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(layout.exists)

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
        assertDoneAlert(in: app, screenshot: "photocard-done-layout")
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

    private func savedStills() -> [String: String] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "pixelWidth == 1080 AND pixelHeight == 1350")
        let assets = PHAsset.fetchAssets(with: .image, options: options)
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

    func testCardKeepsColorAndCoverAfterRotation() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        XCTAssertTrue(app.buttons["filmStill.scene"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["filmStill.layout"].exists)
        app.buttons["filmStill.color"].firstMatch.tap()
        app.buttons["filmStill.print.tide"].firstMatch.tap()
        app.buttons["filmStill.cover"].firstMatch.tap()
        // 라이브 포토카드는 먹지로 시작한다. 백지로 바꾼 것이 회전 뒤에도 남는지 본다.
        let ink = app.buttons["filmStill.cover.white"].firstMatch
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

    /// 칸을 누르면 그 칸이 골라지고 위치 조정이 열린다. 취소하면 그대로 돌아오고, 색감 범위와 사진 줄이 같은 사진을 고른다.
    func testCellTapSelectsThePhotoEverywhere() throws {
        let app = XCUIApplication()
        try selectPhotos(3, in: app)
        let thirdCell = app.buttons["photoPrint.cell.2"].firstMatch
        XCTAssertTrue(thirdCell.waitForExistence(timeout: 8))
        thirdCell.tap()
        let cancel = app.buttons["photoAdjust.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
        XCTAssertTrue(thirdCell.isSelected)
        let third = app.buttons["photoPrint.slot.2"].firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertTrue(third.isSelected)
        // 색감 탭은 사진 줄 대신 색감 범위로 사진을 고른다.
        app.buttons["filmStill.color"].firstMatch.tap()
        let first = app.buttons["photoPrint.gradeScope.0"].firstMatch
        first.tap()
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.buttons["filmStill.scene"].firstMatch.tap()
        XCTAssertTrue(third.waitForExistence(timeout: 5))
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
}
#endif
