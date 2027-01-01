import Foundation

/// HYPE bought with the interest on the exchange's USDC reserves. The interest of a day is counted at 00:00 UTC.
/// Thirty days make an interval; 7 days after its end the sum goes to the Assistance Fund, which spends it on HYPE.
/// Times are in milliseconds.
public struct Buyback: Equatable, Sendable {
    /// The Assistance Fund.
    public static let fund = "0xfefefefefefefefefefefefefefefefefefefefe"
    /// The exchange's address that pays the fund; each sum is put there beforehand.
    public static let payer = "0x5000000000000000000000000000000000000000"
    public static let day = 86_400_000.0
    public static let intervalDays = 30

    public struct Payout: Identifiable, Equatable, Sendable {
        public let number: Int
        public let time: Double
        public let amount: Double
        public var id: Int { number }
    }

    public struct Expected: Identifiable, Equatable, Sendable {
        public let number: Int
        public let time: Double
        /// The days counted so far, and the last one's interest for the days left.
        public let amount: Double
        public let accrued: Double
        public let daysCounted: Int
        /// The due time has passed without the payout: it can come at any later 00:00 UTC.
        public let isLate: Bool
        /// The sum is already at the address that pays the fund.
        public let isFunded: Bool
        public var id: Int { number }
    }

    /// When the first interest was counted.
    public let start: Double
    /// Interest of each day since then.
    public let interest: [Double]
    /// Oldest first.
    public let payouts: [Payout]
    /// USDC waiting at the paying address.
    public let waiting: Double

    /// - Parameters:
    ///   - history: `aqav2InterestHistory` of token 0 (USDC).
    ///   - ledger: `userNonFundingLedgerUpdates` of the paying address.
    public init?(history: JSON, ledger: JSON) {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withFullDate]
        var began: Double?
        var interest: [Double] = []
        for e in history.array where e[1]["active"].bool == true {
            guard let date = dates.date(from: e[0].str), let usd = e[1]["interest"].double else { continue }
            let t = date.timeIntervalSince1970 * 1000
            let first = began ?? t
            began = first
            let index = Int(((t - first) / Buyback.day).rounded())
            guard index >= interest.count, index < 100_000 else { continue }
            // A day missing from the answer counts as the one before it.
            while interest.count < index { interest.append(interest.last ?? usd) }
            interest.append(usd)
        }
        guard let start = began else { return nil }
        self.start = start
        self.interest = interest

        var payouts: [Payout] = []
        var waiting = 0.0
        for e in ledger.array.sorted(by: { $0["time"].dbl < $1["time"].dbl }) {
            let d = e["delta"]
            guard d["token"].str == "USDC", let amount = d["amount"].double else { continue }
            if d["destination"].str.lowercased() == Buyback.payer { waiting += amount }
            guard d["user"].str.lowercased() == Buyback.payer else { continue }
            waiting -= amount
            // On a due day without the money the address sends the few dollars it has.
            guard d["destination"].str.lowercased() == Buyback.fund, amount >= 100_000 else { continue }
            let time = e["time"].dbl
            let number = max(1, Int(((time + 60_000 - Buyback.due(1, start: start)) / (Double(Buyback.intervalDays) * Buyback.day)).rounded(.down)) + 1)
            if let last = payouts.last, last.number == number {
                payouts[payouts.count - 1] = Payout(number: number, time: last.time, amount: last.amount + amount)
            } else {
                payouts.append(Payout(number: number, time: time, amount: amount))
            }
        }
        self.payouts = payouts
        self.waiting = max(0, waiting)
    }

    private static func due(_ number: Int, start: Double) -> Double {
        start + Double(number * intervalDays + 7) * day
    }

    /// When a payout is due (the first ones came a day later).
    public func due(_ number: Int) -> Double { Buyback.due(number, start: start) }

    private func counted(_ number: Int) -> ArraySlice<Double> {
        let from = (number - 1) * Buyback.intervalDays
        guard from >= 0, from < interest.count else { return [] }
        return interest[from..<min(from + Buyback.intervalDays, interest.count)]
    }

    /// The payout after the last one that came, and those after it.
    public func expected(_ count: Int = 1, now: Double) -> [Expected] {
        let first = (payouts.last?.number ?? 0) + 1
        return (first..<(first + max(0, count))).map { number in
            let days = counted(number)
            let accrued = days.reduce(0, +)
            let due = self.due(number)
            let isLate = now > due + 600_000
            return Expected(number: number, time: isLate ? ((now / Buyback.day).rounded(.down) + 1) * Buyback.day : due,
                            amount: accrued + Double(Buyback.intervalDays - days.count) * (interest.last ?? 0),
                            accrued: accrued, daysCounted: days.count, isLate: isLate,
                            isFunded: number == first && waiting >= 100_000)
        }
    }

    /// The middle one of the daily purchases, without the days right after a payout.
    /// - Parameter days: start of the day and the sum of each finished day.
    public func usualDay(_ days: [(time: Double, usd: Double)]) -> Double? {
        let quiet = days.filter { d in !payouts.contains { $0.time > d.time - 1.5 * Buyback.day && $0.time < d.time + Buyback.day } }
        let sums = (quiet.isEmpty ? days : quiet).map(\.usd).sorted()
        guard !sums.isEmpty else { return nil }
        let middle = sums.count / 2
        return sums.count % 2 == 1 ? sums[middle] : (sums[middle - 1] + sums[middle]) / 2
    }
}
