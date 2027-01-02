import SwiftUI

/// What the full-screen market shows.
enum MarketTab: Int, CaseIterable, Identifiable {
    case chart, book, trades

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .chart: return L("Chart")
        case .book: return L("Order book")
        case .trades: return L("Trades")
        }
    }
}

/// The chart, the order book or the trades on the whole screen. The market is switched here too.
struct MarketScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    let market: Market
    @State var tab: MarketTab
    @State private var showPicker = false
    @State private var showIndicators = false
    /// The chart stays where it was while the other tabs are open.
    @State private var chartPlace = ChartPlaceMemory()

    var body: some View {
        let landscape = vSize == .compact
        NavigationStack {
            VStack(spacing: landscape ? 4 : 8) {
                if !landscape {
                    HStack(spacing: 10) {
                        tabs
                        if tab == .trades { TradeFilterMenu() }
                    }
                    .padding(.horizontal)
                } else if tab != .chart {
                    HStack(spacing: 4) {
                        landscapeBar
                        Spacer()
                        if tab == .trades { TradeFilterMenu() }
                    }
                    .padding(.trailing, 10)
                    .padding(.top, 8)
                }
                if tab == .chart { chart(landscape) } else { list }
            }
            .themedBackground()
            // In landscape the height belongs to the content: everything is in one row above it.
            .screenBar(market.name, back: false, landscape: .hidden,
                       leading: { BarButton(icon: "xmark", label: L("Close")) { dismiss() } },
                       center: { MarketButton { showPicker = true } })
            .sheet(isPresented: $showPicker) { MarketPickerSheet() }
            .sheet(isPresented: $showIndicators) { IndicatorsSheet() }
        }
    }

    private var tabs: some View {
        Picker("", selection: $tab) {
            // The long name of the book doesn't fit the landscape row.
            ForEach(MarketTab.allCases) { Text($0 == .book && vSize == .compact ? L("Book") : $0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// Closing, the market and the tabs; the chart has them in the row of its timeframes.
    private var landscapeBar: some View {
        HStack(spacing: 10) {
            CloseIconButton { dismiss() }
            MarketButton(compact: true) { showPicker = true }
            tabs.frame(width: 220)
        }
        .padding(.leading, 10)
    }

    @ViewBuilder
    private func chart(_ landscape: Bool) -> some View {
        if !landscape {
            let px = model.lastPrice(market.id)
            let change = market.prevDayPx > 0 && px > 0 ? px / market.prevDayPx - 1 : market.change24h
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.price(px)).font(.system(size: 22, weight: .bold, design: .monospaced)).foregroundStyle(Color.pnl(change))
                Text(Fmt.pct(change)).font(.subheadline.monospaced()).foregroundStyle(Color.pnl(change))
                Spacer()
            }
            .padding(.horizontal, 12)
        }
        ChartToolbar(leading: landscape ? AnyView(landscapeBar) : nil, onIndicators: { showIndicators = true })
            .padding(.top, landscape ? 8 : 0)
        PriceChartView(market: market, ownPlace: chartPlace)
            .padding(.horizontal, 6)
            .padding(.bottom, landscape ? 2 : 6)
        if !landscape {
            Text(L("Pinch to zoom · drag to scroll · long-press for crosshair"))
                .font(.caption2).foregroundStyle(Color.hlMuted)
                .padding(.bottom, 4)
        }
    }

    private var list: some View {
        ScrollView {
            if tab == .book {
                OrderBookPanel(market: market, rows: 30, wide: true, onPick: { dismiss() })
                    .padding(.horizontal)
            } else {
                TradesPanel(market: market, limit: 500, wide: true)
                    .padding(.horizontal)
            }
        }
        // The book opens on the spread (asks above, bids below); the trades list from the newest.
        .defaultScrollAnchor(tab == .book ? .center : .top)
        .id("\(market.id) \(tab.rawValue)")
    }
}
