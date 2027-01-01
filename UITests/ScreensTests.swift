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
        // The layout follows the phone, with the open tab and the typed order.
        launch(["tradeLayout": "classic"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        type("25", into: app.textFields.element(boundBy: 1))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(4)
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
        tap(app.switches["TP/SL"].firstMatch)
        tap(app.textFields.element(boundBy: 2))
        sleep(2)
        shot("16-trade-tp-keyboard")
        XCTAssertLessThan(app.textFields.element(boundBy: 2).frame.maxY, app.buttons["Done"].firstMatch.frame.minY,
                          "The edited field is under the order button")
        tap(app.buttons["Done"].firstMatch)
        shot("17-trade-after-keyboard")
        tap(app.switches["TP/SL"].firstMatch)

        tap(app.buttons["Hide the tables"].firstMatch)
        tap(app.buttons["Order book"].firstMatch)
        shot("04-trade-big-chart")
        tap(app.buttons["Order book"].firstMatch)
        tap(app.buttons["Show the tables"].firstMatch)

        // Without the order form there is room for the book and the trades at the same time.
        let both = app.buttons["Order book and trades together"].firstMatch
        XCTAssertFalse(both.exists, "The switch is for the hidden order form only")
        tap(app.buttons["Order form"].firstMatch)
        tap(both)
        shot("32-book-and-trades")
        frames("book-and-trades.txt")
        // One unit for both columns, and back to coins for the other tests.
        let units = app.buttons.matching(identifier: "size-unit")
        XCTAssertEqual(units.count, 2, "The book and the trades each have the switch")
        tap(units.element(boundBy: 1))
        shot("48-sizes-in-usd")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Size, USD'")).count, 2, "Both columns are in USD")
        tap(units.element(boundBy: 0))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Size, USD'")).count, 0, "Both columns are in coins")
        tap(app.buttons["Order form"].firstMatch)
        shot("33-form-back")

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

        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot("19-settings-turned-back")
        tap(app.tabBars.buttons["Trade"].firstMatch)
        shot("20-trade-turned-back")
    }

    /// The order sheet of the portrait layout becomes the landscape layout's form.
    func testTurnWithOrderSheet() {
        launch(["tradeLayout": "sheet"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        tap(app.tabBars.buttons["Trade"].firstMatch)
        type("25", into: app.textFields.element(boundBy: 1))
        shot("21-sheet")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(4)
        shot("22-sheet-turned")
        // An open sheet stays; the layout changes when it closes.
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ZEC'")).firstMatch)
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot("23-picker-turned")
        tap(app.buttons["Close"].firstMatch)
        sleep(1)
        shot("24-picker-closed")
    }

    func testLandscapeRussianLight() {
        launch(["tradeLayout": "classic", "language": "ru", "theme": "light"], turned: .landscapeLeft)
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

    /// Chart, book with trades and positions together; the order form is a sheet.
    func testAllInOne() {
        launch(["tradeLayout": "combined", "positionsFolded": "YES"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        shot("29-all-in-one")
        frames("all-in-one.txt")
        tap(app.buttons["size-unit"].firstMatch)
        shot("49-all-in-one-usd")
        tap(app.buttons["size-unit"].firstMatch)
        // The buttons of the bar hide the chart and the book with the trades.
        let chart = app.buttons["Chart"].firstMatch, bookAndTrades = app.buttons["Order book and trades"].firstMatch
        tap(chart)
        shot("65-no-chart")
        XCTAssertFalse(app.buttons["1h"].firstMatch.exists, "The chart is still there")
        tap(bookAndTrades)
        shot("66-positions-only")
        XCTAssertFalse(app.buttons["size-unit"].firstMatch.exists, "The book is still there")
        tap(chart)
        shot("67-no-book")
        tap(bookAndTrades)
        XCTAssertTrue(app.buttons["size-unit"].firstMatch.exists, "The book did not come back")
        // The handle under the book: about seven rows more.
        let handle = app.otherElements["Resize the order book"].firstMatch
        XCTAssertTrue(handle.exists, "No handle under the book")
        if handle.exists {
            let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 110)))
            sleep(1)
            shot("30-deeper-book")
        }
        tap(app.tabBars.buttons["Trade"].firstMatch)
        shot("31-order-sheet")
        XCTAssertTrue(app.buttons["Long ZEC"].firstMatch.exists, "The order form did not open")
        tap(app.buttons["Close"].firstMatch)
        // By now there were enough orders to tell the large ones.
        sleep(8)
        shot("69-large-trades")
        let expand = app.buttons.matching(identifier: "Full screen").allElementsBoundByIndex
        if let trades = expand.filter({ $0.frame.minY > 120 }).max(by: { $0.frame.minX < $1.frame.minX }) { tap(trades) }
        sleep(2)
        shot("70-trades-full")
        // It opened the book the first time: the tab was set together with the presentation.
        XCTAssertTrue(app.buttons["Trades"].firstMatch.isSelected, "The trades' button opened another tab")
        pickBTC("74-picker-over-trades")
        sleep(8)
        shot("75-trades-btc")
        // The same screen has the book and the chart, turned too.
        tap(app.buttons["Order book"].firstMatch)
        shot("78-full-book")
        tap(app.buttons["Chart"].firstMatch)
        sleep(2)
        shot("79-full-chart")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(4)
        shot("80-full-chart-turned")
        tap(app.buttons["Trades"].firstMatch)
        shot("81-full-trades-turned")
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        // An order in several parts says so when tapped. The list moves, so a miss is not a failure.
        let parts = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '×'")).firstMatch
        if parts.exists, parts.isHittable {
            parts.tap()
            sleep(1)
            shot("71-order-in-parts")
        }
    }

    /// The low bar of the portrait screens, the denser market lists, and going back without the system bar.
    func testBars() {
        launch(["tradeLayout": "combined", "positionsFolded": "YES"])
        tap(app.tabBars.buttons["Markets"].firstMatch)
        sleep(3)
        shot("34-markets")
        frames("markets.txt")
        // Three swipes, then the button. Once out of three runs a pass did not go back: say which one and show it.
        for pass in 0..<4 {
            tap(app.buttons["Movers"].firstMatch)
            if pass == 0 { shot("35-movers") }
            XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "No back button")
            if pass < 3 {
                let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
                edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                sleep(2)
            } else {
                tap(app.buttons["Back"].firstMatch)
            }
            let stuck = app.buttons["Back"].firstMatch.exists
            if stuck { shot("60-stuck-\(pass)") }
            XCTAssertFalse(stuck, "Still on the second screen, pass \(pass), by \(pass < 3 ? "swipe" : "button")")
            if stuck { tap(app.buttons["Back"].firstMatch) }
            // The same swipe on the first screen must not hang the stack: the next pass opens Movers again.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.083))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.083)))
            sleep(1)
        }
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        tap(app.buttons["Funding"].firstMatch)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)))
        sleep(1)
        shot("36-trade-scrolled")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ZEC'")).firstMatch)
        shot("37-picker")
        tap(app.buttons["Close"].firstMatch)
        // The book and the trades have such a button too; the chart's is in the bar.
        let expand = app.buttons.matching(identifier: "Full screen").allElementsBoundByIndex
        if let chart = expand.min(by: { $0.frame.minY < $1.frame.minY }) { tap(chart) }
        shot("38-chart")
        pickBTC("76-picker-over-chart")
        sleep(3)
        shot("77-chart-btc")
        tap(app.buttons["Close"].firstMatch)
        tap(app.tabBars.buttons["Portfolio"].firstMatch)
        shot("39-portfolio")
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch)
        app.swipeUp()
        shot("47-portfolio-history")
        tap(app.tabBars.buttons["Tools"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vaults'")).firstMatch)
        sleep(3)
        shot("40-vaults")
    }

    /// The Tools tab, the fees and staking. The account has no stake, and nothing is signed.
    func testTools() {
        launch([:])
        tap(app.tabBars.buttons["Tools"].firstMatch)
        sleep(3)
        shot("41-tools")
        frames("tools.txt")
        // The days until the payout come first in its label.
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'HYPE buyback'")).firstMatch)
        sleep(4)
        shot("61-buyback")
        app.swipeUp()
        shot("62-buyback-below")
        tap(app.buttons["Back"].firstMatch)
        tap(app.buttons["tools-fees"].firstMatch)
        sleep(2)
        shot("42-fees")
        app.swipeUp()
        shot("43-fees-below")
        tap(app.buttons["Back"].firstMatch)
        tap(app.buttons["tools-staking"].firstMatch)
        sleep(3)
        shot("44-staking")
        tap(app.buttons["Stake HYPE"].firstMatch)
        shot("45-stake")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Validator'")).firstMatch)
        sleep(2)
        shot("46-validators")
    }

    /// Settings and the screens in them. A new theme rebuilds everything, and the open screen must stay.
    func testSettings() {
        launch(["theme": "neon"])
        tap(app.tabBars.buttons["Settings"].firstMatch)
        shot("50-settings")
        frames("settings.txt")
        for (n, page) in ["appearance", "orders", "notifications", "security", "connection", "performance"].enumerated() {
            tap(app.buttons["settings-" + page].firstMatch)
            shot("\(51 + n)-settings-" + page)
            if page == "appearance" {
                tap(app.buttons["Ocean"].firstMatch)
                sleep(2)
                shot("57-settings-ocean")
                XCTAssertTrue(app.buttons["Graphite"].firstMatch.exists, "The themes closed after a change")
            }
            tap(app.buttons["Back"].firstMatch)
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot("58-settings-turned")
    }

    /// Payouts to the Assistance Fund on the daily HYPE chart.
    func testBuybackMarks() {
        launch(["tradeLayout": "sheet", "selectedCoin": "HYPE", "interval": "1d"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(7)
        shot("63-hype-chart")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(4)
        shot("64-hype-chart-turned")
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        // The ruler shows the prices of its points on the scale: one tapped point, then both.
        tap(app.buttons["Drawing tools"].firstMatch)
        tap(app.buttons["Ruler"].firstMatch)
        let at = { (x: Double, y: Double) in self.app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        at(0.3, 0.44).tap()
        sleep(1)
        shot("72-ruler-point")
        at(0.55, 0.34).tap()
        sleep(1)
        shot("73-ruler")
        // A long name next to the three buttons of the all-in-one layout.
        app.terminate()
        launch(["tradeLayout": "combined", "selectedCoin": "@107"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        shot("68-long-name")
    }

    /// Position cards fold to the two lines of the landscape layout, all at once or one by one.
    func testFoldedPositions() {
        launch(["tradeLayout": "sheet", "positionsFolded": "NO"])
        tap(app.tabBars.buttons["Trade"].firstMatch)
        sleep(6)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Positions'")).firstMatch)
        app.swipeUp()
        shot("25-cards")
        tap(app.buttons["Fold the cards"].firstMatch)
        shot("26-cards-folded")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '%' AND label CONTAINS '$'")).firstMatch)
        shot("27-one-card-open")
        tap(app.tabBars.buttons["Portfolio"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Positions'")).firstMatch)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        tap(app.buttons["Fold the cards"].firstMatch)
        shot("28-portfolio-folded")
    }

    // MARK: Helpers

    /// Settings go in as launch arguments, which UserDefaults reads before the saved ones.
    private func launch(_ settings: [String: String], turned: UIDeviceOrientation = .portrait) {
        let id = "7D3F6E0A-52C1-4B8E-9A55-0C1E5C0D7A11"
        let account = #"[{"id":"\#(id)","name":"Vault","address":"0x73ce82fb75868af2a687e9889fcf058dd1cf8ce9","kind":"agent"}]"#
        let hex = Data(account.utf8).map { String(format: "%02x", $0) }.joined()
        var all = ["accounts": "<\(hex)>", "activeAccount": id, "selectedCoin": "ZEC", "lastOrderType": "limit",
                   "lastSeenBuild": "1", "confirmOrders": "YES", "language": "en", "theme": "classic"]
        all.merge(settings) { $1 }
        app = XCUIApplication()
        app.launchArguments = all.flatMap { ["-" + $0.key, $0.value] }
        XCUIDevice.shared.orientation = turned
        app.launch()
        sleep(4)
    }

    private func open(_ tab: String, wait: UInt32 = 3) {
        tap(app.buttons[tab].firstMatch)
        sleep(wait)
    }

    private func type(_ text: String, into field: XCUIElement) {
        tap(field)
        app.typeText(text)
        tap(app.buttons["Done"].firstMatch)
    }

    /// The name in the bar of a full-screen chart or trades switches to another market.
    private func pickBTC(_ name: String) {
        tap(app.buttons.matching(identifier: "market").firstMatch)
        shot(name)
        tap(app.staticTexts["BTC"].firstMatch)
        let now = app.buttons.matching(NSPredicate(format: "identifier == 'market' AND label BEGINSWITH 'BTC'")).firstMatch
        XCTAssertTrue(now.waitForExistence(timeout: 5), "The market did not change")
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
