import Foundation

/// One-second candles built from the live trades: the exchange has no candles below one minute.
public struct SecondBars {
    public struct Bar: Equatable {
        public let t: Double           // open time, ms
        public var o, h, l, c, v: Double
    }

    public private(set) var bars: [Bar] = []
    private let limit: Int

    public init(limit: Int = 3600) { self.limit = max(10, limit) }

    /// Seconds without trades get flat candles, so the time axis stays even.
    public mutating func add(timeMs: Double, px: Double, sz: Double) {
        guard px > 0, timeMs.isFinite else { return }
        let t = floor(timeMs / 1000) * 1000
        guard let last = bars.last, t - last.t < Double(limit) * 1000 else {
            bars = [Bar(t: t, o: px, h: px, l: px, c: px, v: sz)]
            return
        }
        if t > last.t {
            var s = last.t + 1000
            while s < t {
                bars.append(Bar(t: s, o: last.c, h: last.c, l: last.c, c: last.c, v: 0))
                s += 1000
            }
            bars.append(Bar(t: t, o: px, h: px, l: px, c: px, v: sz))
            // Trimmed in steps, not on every bar.
            if bars.count > limit + limit / 10 { bars.removeFirst(bars.count - limit) }
            return
        }
        // This second, or a trade that arrived a little late.
        let i = bars.count - 1 - Int((last.t - t) / 1000)
        guard i >= 0 else { return }
        if bars[i].v == 0 && i < bars.count - 1 { bars[i].o = px; bars[i].c = px; bars[i].h = px; bars[i].l = px }
        bars[i].h = max(bars[i].h, px)
        bars[i].l = min(bars[i].l, px)
        if i == bars.count - 1 { bars[i].c = px }
        bars[i].v += sz
    }
}
