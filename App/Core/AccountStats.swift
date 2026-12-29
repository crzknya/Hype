import Foundation
import HyperCore

/// Fees, funding and finished trades of a time range.
struct RangeStats {
    var fees = 0.0            // paid, USD
    var funding = 0.0         // received (+) or paid (−), USD
    var trades = TradeStats()
    var volume = 0.0
}

/// Older fills and funding than the regular history holds, loaded when a long range is opened.
struct LongHistory {
    let user: String
    let start: Date
    let fills: [Fill]
    let funding: [FundingEntry]
}

extension AppModel {
    /// The latest fills the exchange returns in one request; more exist when a response is this long.
    static let fillPage = 2000

    /// Start of a portfolio range: its first history point, so fees and funding cover the same time as the PnL.
    func rangeStart(_ id: String) -> Date {
        if id == "allTime" { return Date(timeIntervalSince1970: 0) }
        let days: Double = id == "day" ? 1 : id == "week" ? 7 : 30
        return portfolioRanges[id]?.pnl.first?.0 ?? Date().addingTimeInterval(-days * 86_400)
    }

    private func needsLongHistory(_ start: Date) -> Bool { start < max(historySince.fills, historySince.funding) }

    /// Fees, funding and closed trades since `start`; nil while the history they need isn't loaded.
    /// TWAP fills are included (the exchange lists them separately).
    func rangeStats(since start: Date) -> RangeStats? {
        guard let user = userAddress, historyUser == user else { return nil }
        var oldFills: [Fill] = [], oldFunding: [FundingEntry] = []
        if needsLongHistory(start) {
            guard let long = longHistory, long.user == user, long.start <= start else { return nil }
            oldFills = long.fills.filter { $0.time < historySince.fills }
            oldFunding = long.funding.filter { $0.time < historySince.funding }
        }
        let key = "\(user)|\(start.timeIntervalSince1970)|\(fills.count)|\(fills.first?.id ?? "")|\(twapFills.count)|\(twapFills.first?.id ?? "")"
            + "|\(fundingHistory.count)|\(fundingHistory.first?.id ?? "")|\(oldFills.count)|\(oldFunding.count)|\(metaLoaded)"
        if let c = rangeStatsCache, c.key == key { return c.stats }

        var r = RangeStats()
        // Oldest first; the lists are newest first.
        let all = (Array(fills.reversed()) + twapFills.reversed() + oldFills).sorted { $0.time < $1.time }
        var perp: [TradeFill] = []
        for f in all {
            let fee = feeUsd(f)
            if f.time >= start { r.fees += fee; r.volume += f.px * f.sz }
            guard f.isPerp else { continue }
            perp.append(TradeFill(coin: f.coin, time: f.time.timeIntervalSince1970 * 1000, startPosition: f.startPosition,
                                  size: f.isBuy ? f.sz : -f.sz, closedPnl: f.closedPnl, fee: fee))
        }
        let from = start.timeIntervalSince1970 * 1000
        r.trades = TradeStats(TradeStats.closedTrades(perp).filter { $0.closedAt >= from })
        r.funding = (fundingHistory + oldFunding).reduce(0) { $1.time >= start ? $0 + $1.usdc : $0 }
        rangeStatsCache = (key, r)
        return r
    }

    /// Loads what `rangeStats(since:)` lacks. False when the exchange did not answer.
    func loadLongHistory(since start: Date) async -> Bool {
        guard let user = userAddress, historyUser == user, needsLongHistory(start) else { return true }
        if let long = longHistory, long.user == user, long.start <= start { return true }
        // One load at a time, shared by the card and the full-screen chart; it goes on if the range is switched back and forth.
        let key = "\(user)|\(start.timeIntervalSince1970)"
        if let load = longHistoryLoad, load.key == key { return await load.task.value }
        longHistoryLoad?.task.cancel()
        let task = Task { await self.fetchLongHistory(user: user, start: start) }
        longHistoryLoad = (key, task)
        let ok = await task.value
        if longHistoryLoad?.key == key { longHistoryLoad = nil }
        return ok
    }

    private func fetchLongHistory(user: String, start: Date) async -> Bool {
        let since = historySince, from = Int64(start.timeIntervalSince1970 * 1000)
        var oldFills: [Fill] = [], oldFunding: [FundingEntry] = []
        if start < since.fills {
            guard let j = await fetchRange("userFillsByTime", user: user, startTime: from,
                                           endTime: Int64(since.fills.timeIntervalSince1970 * 1000),
                                           extra: [("aggregateByTime", .bool(true))], paced: true) else { return false }
            var seen = Set<String>()
            oldFills = j.map(Fill.init).filter { seen.insert($0.id).inserted }
        }
        if start < since.funding {
            guard let j = await fetchRange("userFunding", user: user, startTime: from,
                                           endTime: Int64(since.funding.timeIntervalSince1970 * 1000), maxPages: 100, paced: true) else { return false }
            var seen = Set<String>()
            oldFunding = j.map { FundingEntry($0) }.filter { seen.insert($0.id).inserted }
        }
        guard user == userAddress, !Task.isCancelled else { return false }
        longHistory = LongHistory(user: user, start: start, fills: oldFills, funding: oldFunding)
        return true
    }
}
