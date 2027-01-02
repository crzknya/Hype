import XCTest
@testable import HyperCore

final class TapeTests: XCTestCase {
    private var tid: Int64 = 0

    /// A trade for `usd` at the price of 10, unless told otherwise.
    private func trade(_ usd: Double, px: Double = 10, buy: Bool = true, at time: Double, hash: String = "0xa",
                       taker: String = "taker", maker: String = "maker") -> PublicTrade {
        tid += 1
        return PublicTrade(px: px, sz: usd / px, isBuy: buy, time: Date(timeIntervalSince1970: time), tid: tid, hash: hash,
                           buyer: buy ? taker : maker, seller: buy ? maker : taker)
    }

    func testPartsOfAnOrderAreOneRow() {
        var tape = Tape()
        tape.add([trade(100, px: 10, buy: false, at: 1), trade(90, px: 9, buy: false, at: 1, maker: "other")])
        let id = tape.visible[0].id
        // The rest of it came with the next message, in any order of prices.
        tape.add([trade(95, px: 9.5, buy: false, at: 1)])
        XCTAssertEqual(tape.visible.count, 1)
        let order = tape.visible[0]
        XCTAssertEqual(order.id, id)
        XCTAssertEqual(order.parts, 3)
        XCTAssertEqual(order.px, 9, "A sell went down to the lowest price")
        XCTAssertEqual(order.sz, 30, accuracy: 1e-9)
        XCTAssertEqual(order.usd, 285, accuracy: 1e-9)
        XCTAssertEqual(order.averagePx, 9.5, accuracy: 1e-9)
        XCTAssertEqual(order.taker, "taker")
        XCTAssertNil(order.maker, "Several makers")
    }

    func testOtherOrdersStayApart() {
        var tape = Tape()
        tape.add([trade(1, at: 1), trade(2, at: 1, hash: "0xb"), trade(3, at: 1, taker: "another"), trade(4, buy: false, at: 1),
                  trade(5, at: 2), trade(6, at: 1)])
        XCTAssertEqual(tape.visible.count, 5)
        XCTAssertEqual(tape.visible[0].usd, 5, accuracy: 1e-9, "The newest is first")
        XCTAssertEqual(tape.visible.first { $0.parts == 2 }?.usd ?? 0, 7, accuracy: 1e-9)
        XCTAssertEqual(tape.visible.last?.maker, "maker")
    }

    func testFilterCountsTheWholeOrder() {
        var tape = Tape(minUsd: 1_000)
        tape.add([trade(600, at: 1), trade(500, at: 2)])
        XCTAssertFalse(tape.isEmpty)
        XCTAssertTrue(tape.visible.isEmpty)
        tape.add([trade(600, at: 2), trade(300, at: 3), trade(300, at: 2)])
        XCTAssertEqual(tape.visible.map(\.parts), [3])
        XCTAssertEqual(tape.visible.first?.usd ?? 0, 1_400, accuracy: 1e-9)
        // Large orders outlive the rest of the feed.
        tape.add((0..<600).map { trade(10, at: 10 + Double($0)) })
        XCTAssertEqual(tape.visible.count, 1)
        tape.minUsd = 0
        XCTAssertEqual(tape.visible.count, 500)
        tape.minUsd = 1_000
        XCTAssertTrue(tape.visible.isEmpty)
    }

    func testLevels() {
        var tape = Tape()
        let sizes = [Double](repeating: 1_000, count: 79) + [Double](repeating: 12_000, count: 15) + [Double](repeating: 90_000, count: 6)
        tape.add(sizes.prefix(19).enumerated().map { trade($1, at: Double($0)) })
        XCTAssertEqual(tape.steps, Tape.Steps.least, "Too few orders to compare")
        tape.add(sizes.dropFirst(19).enumerated().map { trade($1, at: 100 + Double($0)) })
        XCTAssertEqual(tape.steps, Tape.Steps(large: 10_000, huge: 100_000))
        XCTAssertEqual(Tape.level(9_999, tape.steps), .small)
        XCTAssertEqual(Tape.level(10_000, tape.steps), .large)
        XCTAssertEqual(Tape.level(100_000, tape.steps), .huge)
        tape.minUsd = 50_000
        XCTAssertEqual(tape.steps, Tape.Steps(large: 100_000, huge: 250_000))
    }

    func testStepsOfAQuietMarketAreNotBelowTheLeast() {
        var tape = Tape()
        tape.add((0..<100).map { trade($0 % 10 == 0 ? 900 : 20, at: Double($0)) })
        XCTAssertEqual(tape.steps, Tape.Steps(large: 5_000, huge: 20_000))
        XCTAssertEqual(Tape.level(4_999, tape.steps), .small)
        XCTAssertEqual(Tape.level(5_000, tape.steps), .large)
        XCTAssertEqual(Tape.level(20_000, tape.steps), .huge)
    }

    func testEqualOrdersAreNotLarge() {
        var tape = Tape()
        tape.add((0..<40).map { trade(10_000, at: Double($0)) })
        XCTAssertEqual(Tape.level(10_000, tape.steps), .small)
    }

    func testRoundSteps() {
        XCTAssertEqual(Tape.round(1_231, before: nil), 1_000)
        XCTAssertEqual(Tape.round(1_500, before: nil), 2_000)
        XCTAssertEqual(Tape.round(1_500, before: 1_000), 1_000, "Close to the value before")
        XCTAssertEqual(Tape.round(1_800, before: 1_000), 2_000)
        XCTAssertEqual(Tape.round(9_007, before: 5_000), 10_000)
    }
}
