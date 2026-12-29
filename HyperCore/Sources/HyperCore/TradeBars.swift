import Foundation

/// Candles that close after a number of trades or a traded amount instead of a time, built from the live trades.
public struct TradeBars {
    public enum Size: Equatable, Sendable {
        case ticks(Int)
        case volume(Double)      // USD
    }

    public struct Trade: Equatable, Sendable {
        public let time: Double  // ms
        public let px, sz: Double
        /// Trades before this one are missing (the connection was down): it starts a new candle.
        public let afterGap: Bool
        public init(time: Double, px: Double, sz: Double, afterGap: Bool = false) {
            self.time = time; self.px = px; self.sz = sz; self.afterGap = afterGap
        }
    }

    public let size: Size
    public private(set) var bars: [SecondBars.Bar] = []
    /// Trades or dollars collected by the last candle.
    public private(set) var filled = 0.0
    private var full = true
    private let limit: Int

    public init(size: Size, limit: Int = 3000) { self.size = size; self.limit = max(10, limit) }

    public var target: Double {
        switch size {
        case .ticks(let n): return Double(max(1, n))
        case .volume(let usd): return max(1, usd)
        }
    }

    /// A trade is never split: one larger than the candle size makes a candle of its own.
    public mutating func add(_ t: Trade) {
        guard t.px > 0, t.time.isFinite else { return }
        if full || t.afterGap || bars.isEmpty {
            // Several candles can open within a millisecond; their times still have to differ.
            let time = bars.last.map { max(t.time, $0.t + 1) } ?? t.time
            bars.append(SecondBars.Bar(t: time, o: t.px, h: t.px, l: t.px, c: t.px, v: t.sz))
            if bars.count > limit + limit / 10 { bars.removeFirst(bars.count - limit) }
            filled = 0
        } else {
            let i = bars.count - 1
            bars[i].h = max(bars[i].h, t.px)
            bars[i].l = min(bars[i].l, t.px)
            bars[i].c = t.px
            bars[i].v += t.sz
        }
        if case .ticks = size { filled += 1 } else { filled += t.px * t.sz }
        full = filled >= target
    }
}
