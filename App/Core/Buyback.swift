import Foundation
import SwiftUI
import HyperCore
import UserNotifications

/// What the Assistance Fund holds and how it buys HYPE.
struct BuybackFund {
    struct Day: Identifiable {
        /// Start of the day, UTC (ms).
        let time: Double
        let usd: Double
        var id: Double { time }
    }

    /// Not spent yet.
    let usdc: Double
    let hype: Double
    /// What the HYPE it holds has cost.
    let cost: Double
    let last24h: Double
    /// Purchases by day, UTC; the last day is not over.
    let days: [Day]
    /// Daily HYPE candles since the first payouts.
    let candles: [Candle]

    init(spot: JSON, portfolio: JSON, fees: JSON, candles: JSON) {
        let balances = spot["balances"].array
        usdc = balances.first { $0["coin"].str == "USDC" }?["total"].dbl ?? 0
        let held = balances.first { $0["coin"].str == "HYPE" }
        hype = held?["total"].dbl ?? 0
        cost = held?["entryNtl"].dbl ?? 0
        last24h = portfolio.array.first { $0[0].str == "day" }?[1]["vlm"].dbl ?? 0
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withFullDate]
        days = fees["dailyUserVlm"].array.compactMap { d in
            guard let date = dates.date(from: d["date"].str) else { return nil }
            // Spot counts twice in the volume for the fee tiers, and the fund trades nothing else.
            return Day(time: date.timeIntervalSince1970 * 1000, usd: (d["userAdd"].dbl + d["userCross"].dbl) / 2)
        }
        self.candles = candles.array.map(Candle.init).sorted { $0.t < $1.t }
    }

    private func dayIndex(_ payout: Buyback.Payout) -> Int? {
        let day = ((payout.time + 60_000) / Buyback.day).rounded(.down) * Buyback.day
        return candles.firstIndex { $0.t == day }
    }

    /// How HYPE moved in the days after a payout; nil until they are over.
    func change(after payout: Buyback.Payout, days: Int) -> Double? {
        guard let i = dayIndex(payout), i + days - 1 < candles.count - 1, candles[i].o > 0 else { return nil }
        return candles[i + days - 1].c / candles[i].o - 1
    }

    /// HYPE at the moment of a payout.
    func price(at payout: Buyback.Payout) -> Double? {
        dayIndex(payout).map { candles[$0].o }
    }
}

/// When to remind about a payout.
enum BuybackReminder: String, CaseIterable, Identifiable {
    case off, evening, payout, morning
    var id: String { rawValue }

    private static let key = "buybackReminder"
    static func load() -> BuybackReminder { UserDefaults.standard.string(forKey: key).flatMap { BuybackReminder(rawValue: $0) } ?? .off }
    func save() { UserDefaults.standard.set(rawValue, forKey: BuybackReminder.key) }

    /// Phone time: the payouts come at 00:00 UTC, which may be night.
    func date(for payout: Date) -> Date? {
        switch self {
        case .off: return nil
        case .payout: return payout
        case .evening:
            return Calendar.current.nextDate(after: payout, matching: DateComponents(hour: 20, minute: 0), matchingPolicy: .nextTime, direction: .backward)
        case .morning:
            return Calendar.current.nextDate(after: payout, matching: DateComponents(hour: 10, minute: 0), matchingPolicy: .nextTime)
        }
    }
}

extension AppModel {
    /// The fund works on the main network only.
    func showsBuybacks(_ m: Market) -> Bool {
        chartLineSettings.buybacks && m.base == "HYPE" && network.isMainnet
    }

    @discardableResult
    func loadBuyback() async -> Bool {
        guard network.isMainnet else { return false }
        async let h = try? await api.info(type: "aqav2InterestHistory", [("token", .int(0))])
        // Since 27 August 2026, when the interest began.
        async let l = try? await api.info(type: "userNonFundingLedgerUpdates", [("user", .str(Buyback.payer)), ("startTime", .int(1_787_788_800_000))])
        let loaded = await (h, l)
        guard network.isMainnet, let history = loaded.0, let ledger = loaded.1, let fresh = Buyback(history: history, ledger: ledger) else { return false }
        buyback = fresh
        buybackLoadedAt = Date()
        scheduleBuybackReminders()
        return true
    }

    /// Hourly, and soon after a payout is due.
    func refreshBuybackIfOld() async {
        let now = Date(), age = now.timeIntervalSince(buybackLoadedAt)
        let due = buyback?.expected(now: buybackLoadedAt.timeIntervalSince1970 * 1000).first?.time ?? 0
        guard buyback == nil || age > 3600 || (age > 120 && now.timeIntervalSince1970 * 1000 > due + 60_000) else { return }
        await loadBuyback()
    }

    func loadBuybackFund() async {
        guard network.isMainnet else { return }
        let user: [(String, MP)] = [("user", .str(Buyback.fund))]
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let candles = MP.map([("coin", .str("HYPE")), ("interval", .str("1d")), ("startTime", .int(1_787_788_800_000)), ("endTime", .int(now))])
        async let s = try? await api.info(type: "spotClearinghouseState", user)
        async let p = try? await api.info(type: "portfolio", user)
        async let f = try? await api.info(type: "userFees", user)
        async let c = try? await api.info(type: "candleSnapshot", [("req", candles)])
        let loaded = await (s, p, f, c)
        guard network.isMainnet, let spot = loaded.0, let portfolio = loaded.1, let fees = loaded.2, let daily = loaded.3 else { return }
        buybackFund = BuybackFund(spot: spot, portfolio: portfolio, fees: fees, candles: daily)
    }

    func chartEvents(_ m: Market) -> [ChartEvent] {
        guard showsBuybacks(m), let b = buyback else { return [] }
        let labels = chartLineSettings.labels
        var events = b.payouts.map {
            ChartEvent(time: $0.time, label: labels ? L("Buyback {0}", Fmt.compactUsd($0.amount)) : "", color: .hlAccent)
        }
        if let next = b.expected(now: Date().timeIntervalSince1970 * 1000).first {
            events.append(ChartEvent(time: next.time, label: labels ? L("Buyback {0}", "≈ " + Fmt.compactUsd(next.amount)) : "",
                                     color: .hlOrange, expected: true))
        }
        return events
    }

    // MARK: Reminders

    func setBuybackReminder(_ r: BuybackReminder) async {
        if r != .off {
            guard await FillAlerts.requestPermission() else {
                show(.error, L("Allow notifications for Hype in the iOS Settings"))
                return
            }
        }
        buybackReminder = r
        r.save()
        scheduleBuybackReminders()
    }

    /// The next three payouts, set anew with fresh sums each time the data is loaded.
    func scheduleBuybackReminders() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<3).map { "buyback-\($0)" })
        guard buybackReminder != .off, let b = buyback else { return }
        for (i, payout) in b.expected(3, now: Date().timeIntervalSince1970 * 1000).enumerated() {
            let time = Date(timeIntervalSince1970: payout.time / 1000)
            guard let date = buybackReminder.date(for: time), date.timeIntervalSinceNow > 1 else { continue }
            let c = UNMutableNotificationContent()
            c.title = L("HYPE buyback")
            let usd = Fmt.compactUsd(payout.amount)
            switch buybackReminder {
            case .evening: c.body = L("The payout is due on {0}, about {1}. It may come a day later.", Fmt.dateTime(time), usd)
            case .payout: c.body = L("The payout is due now, about {0}. The fund spends it on HYPE over the next days.", usd)
            default: c.body = L("The payout was due on {0}, about {1}. Tools show how much is spent.", Fmt.dateTime(time), usd)
            }
            c.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)
            center.add(UNNotificationRequest(identifier: "buyback-\(i)", content: c, trigger: trigger))
        }
    }
}
