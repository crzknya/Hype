import XCTest

/// Takes screenshots of the app on a simulator, so that layouts can be checked without a phone
/// (.github/workflows/screens.yml). It looks at a public vault without a key and places no orders.
@MainActor
final class ScreensTests: XCTestCase {
    private var app: XCUIApplication!
    private let dir = URL(fileURLWithPath: "/tmp/screens")

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func testLandscape() {
        launch(["tradeLayout": "landscape"])
        open("Trade", wait: 10)
        shot("01-trade")
        frames("trade.txt")

        XCUIDevice.shared.orientation = .landscapeRight
        sleep(3)
        shot("02-trade-turned")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)

        tap(app.textFields.firstMatch)
        shot("03-trade-keyboard")
        frames("keyboard.txt")
        tap(app.buttons["Done"].firstMatch)
        // The form's checkbox; the positions' buttons come first.
        let tpsl = app.buttons.matching(identifier: "TP/SL")
        tap(tpsl.element(boundBy: max(0, tpsl.count - 1)))
        tap(app.textFields.element(boundBy: 2))
        shot("16-trade-tp-keyboard")
        tap(app.buttons["Done"].firstMatch)
        shot("17-trade-after-keyboard")
        tap(tpsl.element(boundBy: max(0, tpsl.count - 1)))

        tap(app.buttons["Hide the tables"].firstMatch)
        tap(app.buttons["Order book"].firstMatch)
        shot("04-trade-big-chart")
        tap(app.buttons["Order book"].firstMatch)
        tap(app.buttons["Show the tables"].firstMatch)

        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ZEC'")).firstMatch)
        shot("05-picker")
        tap(app.textFields.firstMatch)
        shot("06-picker-keyboard")
        tap(app.buttons["Close"].firstMatch)

        tap(app.buttons["TP/SL"].firstMatch)
        shot("15-tpsl-sheet")
        tap(app.buttons["Cancel"].firstMatch)

        open("Markets")
        shot("07-markets")
        tap(app.textFields.firstMatch)
        shot("18-markets-keyboard")
        app.typeText("\n")
        open("Portfolio")
        shot("08-portfolio")
        open("Tools")
        shot("09-tools")
        open("Settings")
        shot("10-settings")
    }

    func testLandscapeRussianLight() {
        launch(["tradeLayout": "landscape", "language": "ru", "theme": "light"])
        open("Торговля", wait: 10)
        shot("11-trade-ru-light")
        open("Портфель")
        shot("12-portfolio-ru-light")
    }

    /// The portrait layouts must stay as they were.
    func testPortrait() {
        launch(["tradeLayout": "classic"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(8)
        shot("13-portrait-classic")
        tap(app.tabBars.buttons["Settings"].firstMatch)
        shot("14-portrait-settings")
    }

    // MARK: Helpers

    /// Settings go in as launch arguments, which UserDefaults reads before the saved ones.
    private func launch(_ settings: [String: String]) {
        let id = "7D3F6E0A-52C1-4B8E-9A55-0C1E5C0D7A11"
        let account = #"[{"id":"\#(id)","name":"Vault","address":"0x73ce82fb75868af2a687e9889fcf058dd1cf8ce9","kind":"agent"}]"#
        let hex = Data(account.utf8).map { String(format: "%02x", $0) }.joined()
        var all = ["accounts": "<\(hex)>", "activeAccount": id, "selectedCoin": "ZEC", "lastOrderType": "limit",
                   "lastSeenBuild": "1", "confirmOrders": "YES", "language": "en", "theme": "classic"]
        all.merge(settings) { $1 }
        app = XCUIApplication()
        app.launchArguments = all.flatMap { ["-" + $0.key, $0.value] }
        XCUIDevice.shared.orientation = settings["tradeLayout"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        sleep(4)
    }

    private func open(_ tab: String, wait: UInt32 = 3) {
        tap(app.buttons[tab].firstMatch)
        sleep(wait)
    }

    private func tap(_ e: XCUIElement) {
        guard e.waitForExistence(timeout: 5) else { XCTFail("Not on screen: \(e)"); return }
        e.tap()
        sleep(1)
    }

    /// Where everything is, for the log.
    private func frames(_ name: String) {
        try? app.debugDescription.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        try? s.pngRepresentation.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
