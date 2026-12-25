import Foundation

/// Market-order flow of one bar, in USD.
public struct FlowBar: Equatable, Sendable {
    public var t: Double            // bar open time, ms
    public var buy = 0.0            // market buys
    public var sell = 0.0           // market sells
    public var liqShorts = 0.0      // liquidated shorts (forced buys)
    public var liqLongs = 0.0       // liquidated longs (forced sells)
    public init(t: Double, buy: Double = 0, sell: Double = 0, liqShorts: Double = 0, liqLongs: Double = 0) {
        self.t = t; self.buy = buy; self.sell = sell; self.liqShorts = liqShorts; self.liqLongs = liqLongs
    }

    mutating func add(_ o: FlowBar) {
        buy += o.buy; sell += o.sell; liqShorts += o.liqShorts; liqLongs += o.liqLongs
    }
}

/// History of market orders and liquidations by exchange from the public server of aggr.trade (an open-source
/// trades aggregator): which markets to ask for, the request and the response. No key; about 100 requests per
/// 15 minutes per IP; only the larger coins are collected.
public enum MarketFlow {
    public enum Source: String, CaseIterable, Sendable { case liquidations, hyperliquid, spot }

    public static let host = "https://api.aggr.trade"

    /// Markets of a source for a coin, limited to those the server collects (`products`).
    /// `coin`: Hyperliquid key of a perp ("BTC", "kSHIB", "xyz:NVDA"); `base`: its ticker on other exchanges
    /// (nil when it isn't the same asset there, e.g. stocks).
    public static func markets(_ source: Source, coin: String, base: String?, products: Set<String>) -> [String] {
        var out: [String] = []
        switch source {
        case .hyperliquid:
            out = ["HYPERLIQUID:\(coin)"]
        case .liquidations:
            // The largest markets with liquidation data. HUOBI is left out: it reports every liquidation on both sides.
            guard let up = base?.uppercased(), !up.isEmpty else { return [] }
            let low = up.lowercased()
            out = ["BINANCE_FUTURES:\(low)usdt", "BINANCE_FUTURES:\(low)usdc", "BYBIT:\(up)USDT",
                   "OKEX:\(up)-USDT-SWAP", "BITGET:\(up)USDT", "GATEIO:\(up)_USDT"]
        case .spot:
            guard let up = base?.uppercased(), !up.isEmpty else { return [] }
            let low = up.lowercased()
            out = ["BINANCE:\(low)usdt", "BINANCE:\(low)usdc", "BINANCE:\(low)fdusd", "COINBASE:\(up)-USD", "COINBASE:\(up)-USDT"]
        }
        return out.filter(products.contains)
    }

    /// Ticker on other exchanges: "kSHIB" (1000 SHIB) → "SHIB". Volumes are in USD, so the multiplier doesn't matter.
    public static func base(ofPerp coin: String) -> String? {
        guard !coin.contains(":") else { return nil }      // HIP-3: stocks, indices
        if coin.count > 1, coin.first == "k", coin.dropFirst().allSatisfy({ $0.isUppercase || $0.isNumber }) { return String(coin.dropFirst()) }
        return coin
    }

    /// `from`, `to`, `barMs`: milliseconds. `barMs` must be one of the server's timeframes (up to 1 day).
    public static func url(from: Double, to: Double, barMs: Double, markets: [String]) -> URL? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard let list = markets.joined(separator: "+").addingPercentEncoding(withAllowedCharacters: unreserved),
              let a = Int64(exactly: from.rounded()), let b = Int64(exactly: to.rounded()), let c = Int64(exactly: barMs.rounded())
        else { return nil }
        return URL(string: "\(host)/historical/\(a)/\(b)/\(c)/\(list)")
    }

    public static func products(_ data: Data) throws -> Set<String> {
        guard let list = try JSONSerialization.jsonObject(with: data) as? [String] else { throw URLError(.cannotParseResponse) }
        return Set(list)
    }

    /// Bars by market and open time. Closed bars come as arrays (seconds, order given by `columns`); the last
    /// seconds, not yet written to the server's database, as objects (milliseconds): they add up.
    public static func parse(_ data: Data, barMs: Double) throws -> [String: [Double: FlowBar]] {
        guard barMs > 0, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["results"] as? [Any] else { throw URLError(.cannotParseResponse) }
        if rows.isEmpty { return [:] }
        let col = root["columns"] as? [String: Int] ?? [:]
        var out: [String: [Double: FlowBar]] = [:]
        func num(_ v: Any?) -> Double {
            guard let d = (v as? NSNumber)?.doubleValue, d.isFinite else { return 0 }
            return d
        }
        for row in rows {
            let get: (String) -> Any?
            let ms: Double
            if let a = row as? [Any] {
                get = { k in
                    guard let i = col[k], i >= 0, i < a.count else { return nil }
                    return a[i]
                }
                ms = num(get("time")) * 1000
            } else if let o = row as? [String: Any] {
                get = { o[$0] }
                ms = num(o["time"])
            } else { continue }
            guard ms > 0, let market = get("market") as? String else { continue }
            let t = floor(ms / barMs) * barMs
            let bar = FlowBar(t: t, buy: num(get("vbuy")), sell: num(get("vsell")), liqShorts: num(get("lbuy")), liqLongs: num(get("lsell")))
            if out[market]?[t] != nil { out[market]?[t]?.add(bar) } else { out[market, default: [:]][t] = bar }
        }
        return out
    }

    /// Sum over several markets, sorted by time.
    public static func sum(_ bars: [String: [Double: FlowBar]], markets: [String]) -> [FlowBar] {
        var total: [Double: FlowBar] = [:]
        for m in markets {
            for (t, b) in bars[m] ?? [:] {
                if total[t] != nil { total[t]?.add(b) } else { total[t] = b }
            }
        }
        return total.values.sorted { $0.t < $1.t }
    }

    /// One value per candle (`opens`: ascending open times, ms). Several bars can fall into one candle (weeks from
    /// days). Nil outside `covered` and before the first bar; a covered candle without bars had no trades: zero.
    public static func align(_ bars: [FlowBar], opens: [Double], covered: ClosedRange<Double>) -> [FlowBar?] {
        guard let first = bars.first else { return opens.map { _ in nil } }
        let from = max(covered.lowerBound, first.t)
        var out: [FlowBar?] = opens.map { $0 >= from && $0 <= covered.upperBound ? FlowBar(t: $0) : nil }
        var i = 0
        for b in bars {
            guard let o = opens.first, b.t >= o else { continue }
            while i + 1 < opens.count && opens[i + 1] <= b.t { i += 1 }
            if out[i] != nil { out[i]?.add(b) }
        }
        return out
    }

    /// Cumulative volume delta: running sum of market buys − market sells. `daily`: starts over every UTC day.
    public static func cvd(_ bars: [FlowBar?], daily: Bool) -> [Double?] {
        var sum = 0.0, day = -Double.infinity
        return bars.map { b in
            guard let b else { return nil }
            let d = floor(b.t / 86_400_000)
            if daily && d != day { sum = 0; day = d }
            sum += b.buy - b.sell
            return sum
        }
    }
}
