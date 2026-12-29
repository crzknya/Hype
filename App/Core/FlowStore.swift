import Foundation
import HyperCore

/// Market-order flow behind the Liquidations and CVD indicators, loaded from aggr.trade only while one of them is
/// shown. The server is a third-party one: any failure leaves the rest of the chart alone.
@MainActor @Observable
final class FlowStore {
    /// What the chart needs now.
    struct Request: Equatable {
        var coin: String
        var base: String?
        var barMs: Double                   // server bars (days for 3d / 1w / 1M candles)
        var from: Double                    // open time of the oldest candle, ms
        var maxBars: Double
        var sources: Set<MarketFlow.Source>
        var key: String { "\(coin)|\(Int(barMs))" }
    }

    enum Result {
        case bars([FlowBar], covered: ClosedRange<Double>)
        case loading, unsupported, failed
    }

    /// Everything loaded for one coin and bar size.
    private struct Loaded {
        var markets: [MarketFlow.Source: [String]]
        var bars: [String: [Double: FlowBar]] = [:]
        var from: Double
        var to: Double
        var sums: [MarketFlow.Source: [FlowBar]] = [:]
        var all: Set<String> { Set(markets.values.joined()) }
        mutating func rebuild() { sums = markets.mapValues { MarketFlow.sum(bars, markets: $0) } }
    }

    /// Changes with every update, so the chart redraws.
    private(set) var version = 0

    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var loaded: [String: Loaded] = [:]
    @ObservationIgnored private var recent: [String] = []        // keys of `loaded`, latest last
    @ObservationIgnored private var products: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private static let chunk = 1000.0       // bars per request
    private static let minRefresh = 25.0    // seconds between refreshes of the latest bars

    /// Brings the data up to date; does nothing when it already is. `nil`: no flow indicator is shown.
    func update(_ r: Request?) {
        request = r
        guard r != nil, task == nil, Date() >= retryAt else { return }
        task = Task { [weak self] in
            await self?.run()
            self?.task = nil
        }
    }

    func result(_ source: MarketFlow.Source, coin: String, barMs: Double) -> Result {
        guard let d = loaded["\(coin)|\(Int(barMs))"], let markets = d.markets[source] else { return failures > 0 ? .failed : .loading }
        if markets.isEmpty { return .unsupported }
        return .bars(d.sums[source] ?? [], covered: d.from...max(d.from, d.to))
    }

    private func run() async {
        // Each pass makes at most one request. The request can change meanwhile (another coin, older candles).
        for _ in 0..<8 {
            guard let r = request else { return }
            do {
                if products.isEmpty { products = try MarketFlow.products(await get("\(MarketFlow.host)/products")) }
                guard try await step(r) else { return }
                failures = 0
            } catch {
                failures += 1
                retryAt = Date().addingTimeInterval(min(600, 30 * pow(2, Double(failures - 1))))
                version += 1
                return
            }
        }
    }

    /// Loads one missing piece; false when nothing is missing.
    private func step(_ r: Request) async throws -> Bool {
        let bar = r.barMs, now = Date().timeIntervalSince1970 * 1000
        let current = floor(now / bar) * bar
        let oldest = max(floor(r.from / bar) * bar, current - r.maxBars * bar)
        let d = loaded[r.key]
        let missing = d.map { have in r.sources.contains { have.markets[$0] == nil } } ?? true
        // Nothing yet, another indicator was turned on, or away for too long: load the latest part anew.
        if missing || now - (d?.to ?? 0) > Self.chunk * bar {
            let sources = r.sources.union(d.map { Set($0.markets.keys) } ?? [])
            var markets: [MarketFlow.Source: [String]] = [:]
            for s in sources { markets[s] = MarketFlow.markets(s, coin: r.coin, base: r.base, products: products) }
            var fresh = Loaded(markets: markets, from: max(oldest, current - Self.chunk * bar), to: now)
            if !fresh.all.isEmpty { fresh.bars = try await fetch(fresh.all, from: fresh.from, to: now, bar: bar) }
            fresh.rebuild()
            store(fresh, r.key)
            return true
        }
        guard var have = d, !have.all.isEmpty else { return false }
        if oldest < have.from {
            // Older candles were loaded.
            let from = max(oldest, have.from - Self.chunk * bar)
            merge(try await fetch(have.all, from: from, to: have.from - 1, bar: bar), into: &have, from: from, before: have.from)
            have.from = from
        } else if now - have.to > Self.minRefresh * 1000 {
            // The last bars, replacing the unfinished ones.
            let from = max(have.from, floor(have.to / bar) * bar - bar)
            merge(try await fetch(have.all, from: from, to: now, bar: bar), into: &have, from: from, before: .infinity)
            have.to = now
        } else { return false }
        have.rebuild()
        store(have, r.key)
        return true
    }

    /// Replaces the bars in [from, before).
    private func merge(_ new: [String: [Double: FlowBar]], into d: inout Loaded, from: Double, before: Double) {
        for m in d.all {
            var bars = (d.bars[m] ?? [:]).filter { $0.key < from || $0.key >= before }
            for (t, b) in new[m] ?? [:] where t >= from && t < before { bars[t] = b }
            d.bars[m] = bars
        }
    }

    private func store(_ d: Loaded, _ key: String) {
        loaded[key] = d
        recent.removeAll { $0 == key }
        recent.append(key)
        // A few latest charts stay in memory, so switching back is instant.
        while recent.count > 6 { loaded[recent.removeFirst()] = nil }
        version += 1
    }

    private func fetch(_ markets: Set<String>, from: Double, to: Double, bar: Double) async throws -> [String: [Double: FlowBar]] {
        guard let url = MarketFlow.url(from: from, to: to, barMs: bar, markets: markets.sorted()) else { throw URLError(.badURL) }
        let data = try await get(url.absoluteString)
        // Hundreds of kilobytes: parsed off the main thread.
        return try await Task.detached(priority: .userInitiated) { try MarketFlow.parse(data, barMs: bar) }.value
    }

    private func get(_ url: String) async throws -> Data {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        let (data, resp) = try await session.data(from: u)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

extension CandleInterval {
    /// Bar size asked from aggr.trade: it has no 3-day, week or month bars, those are summed from days.
    var flowBarMs: Double { min(seconds, 86_400) * 1000 }
}

extension AppModel {
    /// Keeps the data of the shown Liquidations / CVD indicators up to date.
    func updateFlow() {
        let sources = Set(indicators.filter(\.visible).compactMap(\.kind.flowSource))
        guard !sources.isEmpty, network.isMainnet, !interval.isLocal, tab == .trade, !isBackgrounded, let first = candles.first,
              // A spot key ("@107") says nothing about the coin until the market list is loaded.
              selectedMarket != nil || !selectedCoin.hasPrefix("@") else { flow.update(nil); return }
        flow.update(FlowStore.Request(coin: selectedCoin, base: flowBase, barMs: interval.flowBarMs, from: first.t,
                                      // Days behind weekly candles: enough for about 3 years.
                                      maxBars: interval.isAggregated ? 1000 : 3000, sources: sources))
    }

    /// Ticker of the selected market on other exchanges; nil for stocks and other HIP-3 markets.
    private var flowBase: String? {
        if let m = selectedMarket, m.isSpot { return m.base }
        return MarketFlow.base(ofPerp: selectedCoin)
    }

    /// Input of a flow indicator: a value per candle, or why there is none.
    func flowInput(_ source: MarketFlow.Source) -> FlowInput {
        guard network.isMainnet else { return .note(L("No data for this market")) }
        guard !interval.isLocal else { return .note(L("Not available on this timeframe")) }
        switch flow.result(source, coin: selectedCoin, barMs: interval.flowBarMs) {
        case .loading: return .note(L("Loading…"))
        case .unsupported: return .note(L("No data for this market"))
        case .failed: return .note(L("aggr.trade is not responding"))
        case let .bars(bars, covered):
            return bars.isEmpty ? .note(L("No data for this market"))
                : .bars(MarketFlow.align(bars, opens: candles.map(\.t), covered: covered))
        }
    }
}

enum FlowInput {
    case bars([FlowBar?])
    case note(String)
}
