import Foundation

/// One fill of a perp position, as needed to find finished trades.
public struct TradeFill: Sendable {
    public var coin: String
    public var time: Double            // ms
    public var startPosition: Double   // signed position before the fill
    public var size: Double            // signed: + buy, − sell
    public var closedPnl: Double       // before fees, as the exchange reports it
    public var fee: Double             // USD
    public init(coin: String, time: Double, startPosition: Double, size: Double, closedPnl: Double, fee: Double) {
        self.coin = coin; self.time = time; self.startPosition = startPosition; self.size = size
        self.closedPnl = closedPnl; self.fee = fee
    }
}

/// A trade from opening a position to closing it completely (or turning it to the other side).
public struct ClosedTrade: Equatable, Sendable {
    public let coin: String
    public let closedAt: Double        // ms
    public let pnl: Double             // after fees, without funding
}

public struct TradeStats: Equatable, Sendable {
    public var count = 0
    public var wins = 0
    public var grossWin = 0.0
    public var grossLoss = 0.0         // positive
    public init() {}

    public var losses: Int { count - wins }
    public var net: Double { grossWin - grossLoss }
    public var winRate: Double? { count > 0 ? Double(wins) / Double(count) : nil }
    public var averageWin: Double? { wins > 0 ? grossWin / Double(wins) : nil }
    public var averageLoss: Double? { losses > 0 ? grossLoss / Double(losses) : nil }
    /// Won ÷ lost dollars; nil without losses.
    public var profitFactor: Double? { grossLoss > 0 ? grossWin / grossLoss : nil }

    public init(_ trades: [ClosedTrade]) {
        for t in trades {
            count += 1
            if t.pnl > 0 { wins += 1; grossWin += t.pnl } else { grossLoss -= t.pnl }
        }
    }

    /// Finished trades in `fills` (oldest first). A position opened before the first fill still counts when it is
    /// closed; only the fees of its missing part are unknown.
    public static func closedTrades(_ fills: [TradeFill]) -> [ClosedTrade] {
        var running: [String: Double] = [:]
        var out: [ClosedTrade] = []
        for f in fills {
            let after = f.startPosition + f.size
            let eps = 1e-9 * max(1, abs(f.startPosition))
            if abs(f.startPosition) <= eps { running[f.coin] = 0 }
            let pnl = (running[f.coin] ?? 0) + f.closedPnl - f.fee
            let wasOpen = abs(f.startPosition) > eps
            if wasOpen && (abs(after) <= eps || (f.startPosition > 0) != (after > 0)) {
                out.append(ClosedTrade(coin: f.coin, closedAt: f.time, pnl: pnl))
                running[f.coin] = 0
            } else {
                running[f.coin] = pnl
            }
        }
        return out
    }
}
