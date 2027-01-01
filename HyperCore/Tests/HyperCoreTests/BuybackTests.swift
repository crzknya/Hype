import XCTest
@testable import HyperCore

/// Transfers and dates as the exchange returned them on 1 January 2027; the interest is rounded to 100 a day.
final class BuybackTests: XCTestCase {
    private func ms(_ s: String) -> Double { ISO8601DateFormatter().date(from: s)!.timeIntervalSince1970 * 1000 }

    private func history(days: Int) -> JSON {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        // Two days before the start, which the exchange lists as not active.
        return .array((-2..<days).map { i -> JSON in
            let date = Date(timeIntervalSince1970: ms("2026-08-27T00:00:00Z") / 1000 + Double(i) * 86_400)
            return .array([.string(f.string(from: date)), .object(["interest": .string("100.0"), "active": .bool(i >= 0)])])
        })
    }

    private func send(_ time: String, from: String, to: String, _ amount: String, token: String = "USDC") -> JSON {
        .object(["time": .number(ms(time) + 2), "delta": .object([
            "type": .string("send"), "user": .string(from), "destination": .string(to), "token": .string(token), "amount": .string(amount)])])
    }

    private let treasury = "0x8536a52900b5e7b23b08d6dcc50fd5689b5e270c"

    private var ledger: [JSON] {
        [send("2026-10-03T00:00:00Z", from: Buyback.payer, to: Buyback.fund, "2.0"),
         send("2026-10-03T02:43:10Z", from: treasury, to: Buyback.payer, "14580777.21"),
         send("2026-10-03T11:46:32Z", from: treasury, to: Buyback.payer, "1.0", token: "LIQD"),
         send("2026-10-04T00:00:00Z", from: Buyback.payer, to: Buyback.fund, "14580774.6853202805"),
         send("2026-11-02T18:37:41Z", from: treasury, to: Buyback.payer, "15916962.953"),
         send("2026-11-03T00:00:00Z", from: Buyback.payer, to: Buyback.fund, "15916960.6550672296"),
         send("2026-12-02T20:00:00Z", from: treasury, to: Buyback.payer, "14914631.0"),
         send("2026-12-03T00:00:00Z", from: Buyback.payer, to: Buyback.fund, "14914630.0"),
         send("2026-12-31T20:00:00Z", from: treasury, to: Buyback.payer, "13748498.0")]
    }

    func testPayoutsAndTheNextOne() throws {
        let paid = ledger + [send("2027-01-01T00:00:00Z", from: Buyback.payer, to: Buyback.fund, "13748497.0")]
        let b = try XCTUnwrap(Buyback(history: history(days: 128), ledger: .array(paid.reversed())))
        XCTAssertEqual(b.start, ms("2026-08-27T00:00:00Z"))
        XCTAssertEqual(b.interest.count, 128)
        XCTAssertEqual(b.payouts.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(b.payouts[1].amount, 15_916_960.655, accuracy: 0.01)
        // The first three were due a day before they came, the fourth came in time.
        XCTAssertEqual(b.due(1), ms("2026-10-03T00:00:00Z"))
        XCTAssertEqual(b.due(4), ms("2027-01-01T00:00:00Z"))

        let next = b.expected(3, now: ms("2027-01-01T14:00:00Z"))
        XCTAssertEqual(next.map(\.number), [5, 6, 7])
        XCTAssertEqual(next.map(\.time), [ms("2027-01-31T00:00:00Z"), ms("2027-03-02T00:00:00Z"), ms("2027-04-01T00:00:00Z")])
        XCTAssertEqual(next[0].daysCounted, 8)
        XCTAssertEqual(next[0].accrued, 800, accuracy: 0.001)
        XCTAssertEqual(next.map(\.amount), [3000, 3000, 3000])
        XCTAssertFalse(next[0].isLate)
        XCTAssertFalse(next[0].isFunded)
    }

    func testWaitingAndLate() throws {
        let b = try XCTUnwrap(Buyback(history: history(days: 128), ledger: .array(ledger)))
        let before = b.expected(now: ms("2026-12-31T21:00:00Z"))[0]
        XCTAssertEqual(before.number, 4)
        XCTAssertEqual(before.time, ms("2027-01-01T00:00:00Z"))
        XCTAssertEqual(before.daysCounted, 30)
        XCTAssertTrue(before.isFunded)
        XCTAssertFalse(before.isLate)
        // Not there half an hour later: the next chance is the next midnight.
        let late = b.expected(now: ms("2027-01-01T00:30:00Z"))[0]
        XCTAssertTrue(late.isLate)
        XCTAssertEqual(late.time, ms("2027-01-02T00:00:00Z"))
    }

    func testUsualDay() throws {
        let b = try XCTUnwrap(Buyback(history: history(days: 128), ledger: .array(ledger)))
        // 3 December is a payout's day and 4 December the one after it.
        let days = [("2026-12-01", 1.0), ("2026-12-02", 3.0), ("2026-12-03", 90.0), ("2026-12-04", 80.0), ("2026-12-05", 2.5)]
            .map { (time: ms($0.0 + "T00:00:00Z"), usd: $0.1) }
        XCTAssertEqual(b.usualDay(days), 2.5)
        XCTAssertNil(b.usualDay([]))
    }

    func testNothingToShow() {
        XCTAssertNil(Buyback(history: .array([]), ledger: .array([])))
        XCTAssertNil(Buyback(history: .null, ledger: .null))
    }
}
