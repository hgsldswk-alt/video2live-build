import StoreKitTest
import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    private func launch(_ language: String = "en", arguments: [String] = ["-reset", "-skip-first-paywall", "-home"]) {
        let locale: String
        switch language {
        case "zh-Hans": locale = "zh_CN"
        case "zh-Hant": locale = "zh_TW"
        case "ja": locale = "ja_JP"
        default: locale = "en_US"
        }
        app.launchArguments = ["-seed", "-AppleLanguages", "(\(language))", "-AppleLocale", locale] + arguments
        app.launch()
    }

    private func button(_ id: String) -> XCUIElement { app.buttons.matching(identifier: id).firstMatch }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func tap(_ id: String, timeout: TimeInterval = 8, scroll: Bool = false) {
        let action = button(id)
        if !action.waitForExistence(timeout: timeout), scroll { app.swipeUp() }
        if scroll {
            for _ in 0..<3 {
                if action.exists && action.isHittable { break }
                app.swipeUp()
            }
        }
        XCTAssertTrue(action.exists && action.isHittable, "\(id) must be visible")
        action.tap()
    }

    private func select() {
        tap("home.select")
        tap("seed.movie")
        XCTAssertTrue(button("edit.save").waitForExistence(timeout: 120), "11-30 诊断（示例视频在模拟器现编 150 帧，慢机 40 秒不够）：没进编辑页，当时界面：" + app.debugDescription)
    }

    private func save() {
        tap("edit.save")
        XCTAssertTrue(element("done.saved").waitForExistence(timeout: 90), app.debugDescription)
    }

    func testReviewDemo() {
        launch()
        select()
        let trim = element("timeline.start")
        let cover = element("timeline.cover")
        let timeline = element("edit.timeline")
        XCTAssertTrue(trim.waitForExistence(timeout: 8))
        let beforeTrim = trim.value as? String
        trim.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.12, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)))
        XCTAssertNotEqual(trim.value as? String, beforeTrim)
        let beforeCover = cover.value as? String
        cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.12, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)))
        XCTAssertNotEqual(cover.value as? String, beforeCover)
        save()
        XCTAssertTrue(element("done.wallpaper").exists)
        tap("done.another", scroll: true)
        tap("seed.movie")
        XCTAssertTrue(button("edit.save").waitForExistence(timeout: 120), "11-30 诊断（示例视频在模拟器现编 150 帧，慢机 40 秒不够）：没进编辑页，当时界面：" + app.debugDescription)
    }

    func testColdStartOffersVideoPicker() {
        launch(arguments: ["-reset", "-skip-first-paywall"])
        tap("seed.movie")
        XCTAssertTrue(button("edit.save").waitForExistence(timeout: 120), "11-30 诊断（示例视频在模拟器现编 150 帧，慢机 40 秒不够）：没进编辑页，当时界面：" + app.debugDescription)
    }

    func testFeaturePaywallCanCloseWithoutLosingEdit() {
        launch()
        select()
        let original = element("edit.cover-time").label
        tap("edit.full", scroll: true)
        XCTAssertTrue(element("paywall.title").waitForExistence(timeout: 8))
        XCTAssertTrue(button("paywall.sample").exists)
        tap("paywall.close")
        XCTAssertTrue(button("edit.save").waitForExistence(timeout: 8))
        XCTAssertEqual(element("edit.cover-time").label, original)
    }

    func testFirstPaywallShownOnlyOnce() {
        launch(arguments: ["-reset", "-first-paywall"])
        XCTAssertTrue(element("paywall.title").waitForExistence(timeout: 8))
        tap("paywall.done")
        XCTAssertTrue(button("seed.movie").waitForExistence(timeout: 8))
        app.terminate()
        launch(arguments: ["-home"])
        XCTAssertTrue(button("home.select").waitForExistence(timeout: 8))
        XCTAssertFalse(element("paywall.title").waitForExistence(timeout: 2))
    }

    func testPresetUsersPreviewBeforeImporting() {
        launch()
        tap("home.settings")
        tap("settings.preset")
        let field = app.textFields.matching(identifier: "preset.input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("LIVE1:O,2.4,1")
        XCTAssertFalse(element("preset.preview-card").exists)
        tap("preset.preview")
        XCTAssertTrue(element("preset.preview-card").waitForExistence(timeout: 8))
        tap("preset.apply", scroll: true)
        XCTAssertTrue(element("preset.message").waitForExistence(timeout: 8))
    }

    func testStoreScreenshots() throws {
        for language in ["en", "zh-Hans", "zh-Hant", "ja"] {
            launch(language)
            XCTAssertTrue(button("home.select").waitForExistence(timeout: 8))
            try shot("store-\(language)-01-home")
            select()
            XCTAssertTrue(element("edit.cover-time").waitForExistence(timeout: 8))
            try shot("store-\(language)-02-edit")
            save()
            try shot("store-\(language)-03-saved")
            tap("done.guide", scroll: true)
            XCTAssertTrue(element("page.wallpaper.more").waitForExistence(timeout: 8))
            try shot("store-\(language)-04-wallpaper")
            tap("page.back")
            tap("done.share", scroll: true)
            XCTAssertTrue(button("share.card").waitForExistence(timeout: 8))
            try shot("store-\(language)-05-share")
            app.terminate()
        }
    }

    func testPaidScreenshot() throws {
        let session = try SKTestSession(configurationFileNamed: "Products")
        session.disableDialogs = true
        session.clearTransactions()
        launch("zh-Hans", arguments: ["-reset", "-home", "-first-paywall", "-storekit-test"])
        XCTAssertTrue(button("paywall.buy").waitForExistence(timeout: 20))
        try shot("paid-01-paywall")
    }

    private func shot(_ name: String) throws {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["SHOTS_DIR"] ??
                      ProcessInfo.processInfo.environment["TEST_RUNNER_SHOTS_DIR"] {
            do {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try screenshot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
            } catch {
                let note = XCTAttachment(string: "Use xcresult attachment: \(error)")
                note.lifetime = .keepAlways
                add(note)
            }
        }
    }
}
