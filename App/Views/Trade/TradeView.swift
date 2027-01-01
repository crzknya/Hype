import SwiftUI

/// Trade screen layouts, selectable in Settings.
enum TradeLayout: String, CaseIterable, Identifiable, Codable {
    case sheet, tabs, classic, combined
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sheet: return L("Order sheet")
        case .tabs: return L("Two tabs")
        case .classic: return L("Classic")
        case .combined: return L("All in one")
        }
    }
    var help: String {
        switch self {
        case .sheet: return L("Chart, order book and positions full width; Long/Short open the order form in a sheet.")
        case .tabs: return L("Separate Chart and Order tabs at the top of the trade screen.")
        case .classic: return L("Order form and order book side by side under a collapsible chart.")
        case .combined: return L("Chart, order book with trades beside it, and positions together. Tap Trade again or a price in the book for the order form.")
        }
    }
}

struct OrderSheetRequest: Identifiable {
    let id = UUID()
    let isBuy: Bool
}

struct TradeView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var rightPanel = 0   // classic layout: 0 book, 1 trades
    @State private var depthFullScreen = false
    @State private var depthTab = 0
    @State private var chartFullScreen = false
    @State private var showIndicators = false
    @State private var orderBar = OrderBarState()
    @State private var dragStartHeight: Double?
    /// Its own height: with ten rows of the book, two folded positions still fit above the tab bar.
    @AppStorage("allInOneChartHeight") private var combinedChartHeight = 234.0
    /// The chart keeps another height for the time the book is hidden; 0 = not set yet.
    @AppStorage("allInOneChartHeightNoBook") private var chartHeightNoBook = 0.0
    @AppStorage("allInOneChart") private var combinedChart = true
    @AppStorage("allInOneBook") private var combinedBook = true
    @State private var page = 0               // tabs layout: 0 chart, 1 order
    @State private var pageSide: Bool?        // side requested when switching to the order tab
    @State private var orderSheet: OrderSheetRequest?
    @State private var lastSide = true
    @AppStorage(LandscapeTrade.formKey) private var landscapeForm = true

    /// Space between the parts of the portrait page.
    static let spacing: CGFloat = 10

    var body: some View {
        NavigationStack {
            Group {
                if model.landscape { landscapePage } else { portraitPage }
            }
            .themedBackground()
            // The landscape page has its own header row; the height belongs to the chart.
            .screenBar(L("Trade"), back: false, landscape: .hidden,
                       leading: { favoriteButton }, center: { MarketButton { showPicker = true } }, trailing: { chartButton })
            // No keyboard toolbar here: its floating Done covered the Long / Short button; the order bar
            // carries its own Done while the keyboard is up.
            .sheet(isPresented: $showPicker) { MarketPickerSheet() }
            .onChange(of: model.tradeTabReselected) { _, _ in
                if model.landscape {
                    withAnimation(.easeOut(duration: 0.2)) { landscapeForm.toggle() }
                    return
                }
                switch model.tradeLayout {
                case .tabs: withAnimation { page = page == 0 ? 1 : 0 }
                case .sheet, .combined: orderSheet = orderSheet == nil ? OrderSheetRequest(isBuy: lastSide) : nil
                case .classic: break
                }
            }
            .sheet(item: $orderSheet) { req in
                if let m = model.selectedMarket { OrderSheet(market: m, isBuy: req.isBuy) }
            }
            .fullScreenCover(isPresented: $chartFullScreen) {
                if let m = model.selectedMarket { ChartScreen(market: m) }
            }
            .sheet(isPresented: $showIndicators) { IndicatorsSheet() }
            .fullScreenCover(isPresented: $depthFullScreen) {
                if let m = model.selectedMarket { MarketDepthScreen(market: m, tab: depthTab) }
            }
            .onChange(of: model.pendingPrice) { _, p in
                // A price tapped in the book opens the order form where it isn't on screen.
                guard p != nil else { return }
                if model.landscape {
                    if !landscapeForm { withAnimation(.easeOut(duration: 0.2)) { landscapeForm = true } }
                    return
                }
                switch model.tradeLayout {
                case .sheet, .combined: if orderSheet == nil { orderSheet = OrderSheetRequest(isBuy: lastSide) }
                case .tabs: if page == 0 { withAnimation { page = 1 } }
                case .classic: break
                }
            }
        }
    }

    // MARK: Bar

    private var favoriteButton: some View {
        let on = model.favorites.contains(model.selectedCoin)
        return BarButton(icon: on ? "star.fill" : "star", label: L("Favorites"), color: on ? Color.hlYellow : Color.hlMuted) {
            model.toggleFavorite(model.selectedCoin)
        }
    }

    @ViewBuilder
    private var chartButton: some View {
        if model.tradeLayout == .classic {
            BarButton(icon: model.showChart ? "chart.xyaxis.line" : "chart.line.flattrend.xyaxis", label: L("Chart")) {
                withAnimation { model.showChart.toggle() }
            }
        } else {
            if model.tradeLayout == .combined {
                panelSwitch("chart.xyaxis.line", L("Chart"), $combinedChart)
                panelSwitch("list.bullet.rectangle", L("Order book and trades"), $combinedBook)
            }
            BarButton(icon: "arrow.up.left.and.arrow.down.right", label: L("Full screen")) { chartFullScreen = true }
        }
    }

    /// Shows or hides a part of the all-in-one layout.
    private func panelSwitch(_ icon: String, _ label: String, _ on: Binding<Bool>) -> some View {
        BarButton(icon: icon, label: label, color: on.wrappedValue ? Color.hlAccent : Color.hlMuted.opacity(0.7)) {
            withAnimation(.easeOut(duration: 0.2)) { on.wrappedValue.toggle() }
            Haptics.tap(enabled: model.haptics)
        }
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }

    // MARK: Layouts

    private var portraitPage: some View {
        ScrollView {
            VStack(spacing: Self.spacing) {
                if let m = model.selectedMarket {
                    TradeHeader(market: m)
                    switch model.tradeLayout {
                    case .sheet: sheetLayout(m)
                    case .tabs: tabsLayout(m)
                    case .classic: classicLayout(m)
                    case .combined: combinedLayout(m)
                    }
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if let m = model.selectedMarket { bottomBar(m) }
        }
    }

    @ViewBuilder
    private var landscapePage: some View {
        if let m = model.selectedMarket {
            LandscapeTrade(market: m, bar: orderBar,
                           onPickMarket: { showPicker = true },
                           onFullScreen: { chartFullScreen = true },
                           onIndicators: { showIndicators = true },
                           onDepth: { tab in depthTab = tab; depthFullScreen = true })
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func sheetLayout(_ m: Market) -> some View {
        chartSection(m)
        MarketDataTabs(market: m) { tab in depthTab = tab; depthFullScreen = true }
            .padding(.horizontal, 10)
    }

    @ViewBuilder
    private func tabsLayout(_ m: Market) -> some View {
        Picker("", selection: $page) {
            Text(L("Chart")).tag(0)
            Text(L("Order")).tag(1)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 10)
        // A side requested by the Long / Short buttons applies once; switching tabs back keeps the user's choice.
        .onChange(of: page) { _, p in if p == 0 { pageSide = nil } }
        if page == 0 {
            chartSection(m)
            MarketDataTabs(market: m) { tab in depthTab = tab; depthFullScreen = true }
                .padding(.horizontal, 10)
        } else {
            formAndBook(m)
            AccountPanel(coin: m.id).padding(.horizontal, 10)
        }
    }

    @ViewBuilder
    private func classicLayout(_ m: Market) -> some View {
        if model.showChart { chartSection(m) }
        formAndBook(m)
        AccountPanel(coin: m.id).padding(.horizontal, 10)
    }

    /// Everything to watch on one screen; the order form comes as a sheet.
    @ViewBuilder
    private func combinedLayout(_ m: Market) -> some View {
        if combinedChart { chartSection(m) }
        if combinedBook {
            BookAndTrades(market: m) { tab in depthTab = tab; depthFullScreen = true }
                .padding(.horizontal, 10)
        }
        AccountPanel(coin: m.id, underTrades: true).padding(.horizontal, 10)
    }

    @ViewBuilder
    private func bottomBar(_ m: Market) -> some View {
        switch model.tradeLayout {
        case .sheet, .combined:
            // No Long / Short bar: the order sheet opens by tapping Trade again or a price in the book.
            EmptyView()
        case .tabs:
            // Chart page: no Long / Short bar (orders are placed on the Order page).
            if page == 1 {
                OrderActionBar(bar: orderBar)
            }
        case .classic:
            OrderActionBar(bar: orderBar)
        }
    }

    /// Order form with a compact book/trades column (tabs and classic layouts).
    private func formAndBook(_ m: Market) -> some View {
        HStack(alignment: .top, spacing: 8) {
            OrderFormView(market: m, bar: orderBar, initialBuy: pageSide)
                .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                // Same underline tabs as the rest of the trade screen; full screen sits in the tab row.
                HStack(spacing: 2) {
                    UnderlineTabs(items: [.init(id: 0, title: L("Book")), .init(id: 1, title: L("Trades"))],
                                  selection: $rightPanel, spacing: 12)
                    Button { depthTab = rightPanel; depthFullScreen = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11))
                            .frame(width: 22, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.hlMuted)
                    .accessibilityLabel(L("Full screen"))
                }
                if rightPanel == 1 {
                    HStack { TradeFilterMenu(); Spacer() }
                }
                if rightPanel == 0 { OrderBookPanel(market: m) } else { TradesPanel(market: m) }
            }
            .frame(width: 148)
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder
    private func chartSection(_ m: Market) -> some View {
        VStack(spacing: 0) {
            // Full screen is in the navigation bar except in the classic layout (its bar button toggles the chart).
            ChartToolbar(onFullScreen: model.tradeLayout == .classic ? { chartFullScreen = true } : nil,
                         onIndicators: { showIndicators = true })
                .padding(.bottom, 4)
            PriceChartView(market: m, inScrollingPage: true)
                .frame(height: chartHeight)
                .padding(.horizontal, 6)
            resizeHandle
        }
    }

    private var chartHeight: Double {
        get {
            guard model.tradeLayout == .combined else { return model.chartHeight }
            return combinedBook || chartHeightNoBook == 0 ? combinedChartHeight : chartHeightNoBook
        }
        nonmutating set {
            if model.tradeLayout != .combined {
                model.chartHeight = newValue
            } else if combinedBook {
                combinedChartHeight = newValue
            } else {
                chartHeightNoBook = newValue
            }
        }
    }

    /// Drag to change the chart height (persisted).
    private var resizeHandle: some View {
        GrabBar()
            .highPriorityGesture(
                // Global coordinates: the handle moves while the chart resizes, so local translation would oscillate.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        let start = dragStartHeight ?? chartHeight
                        dragStartHeight = start
                        chartHeight = min(560, max(140, start + v.translation.height))
                    }
                    .onEnded { _ in
                        dragStartHeight = nil
                        Haptics.tap(enabled: model.haptics)
                    }
            )
            .accessibilityLabel(L("Resize chart"))
            .padding(.bottom, -Self.spacing)
    }
}

/// The selected market's name in a bar; a tap opens the list of markets.
struct MarketButton: View {
    @Environment(AppModel.self) private var model
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(model.selectedMarket?.name ?? model.selectedCoin).font(.headline)
                if let m = model.selectedMarket, !m.isSpot { Badge(text: "\(m.maxLeverage)x") }
                if let m = model.selectedMarket, m.isSpot { Badge(text: "SPOT", color: Color.hlOrange) }
                if let m = model.selectedMarket, m.isHip3 { Badge(text: m.dex, color: Color.hlOrange) }
                Image(systemName: "chevron.down").font(.caption)
            }
            .foregroundStyle(Color.hlAccent)
            .frame(height: BarIcon.size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(L("Select market"))
        .accessibilityIdentifier("market")
    }
}

/// Handle between two parts of the trade screen. It sits close to both and is easier to hit than it looks.
struct GrabBar: View {
    var body: some View {
        ZStack {
            Color.clear.frame(height: 12)
            Capsule().fill(Color.hlMuted.opacity(0.28)).frame(width: 36, height: 4)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle().inset(by: -8))
        .accessibilityElement()
    }
}

struct TradeHeader: View {
    @Environment(AppModel.self) private var model
    let market: Market
    @State private var now = Date()
    /// Open interest in coins instead of USD (tap to switch).
    @AppStorage("oiInCoins") private var oiInCoins = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let px = model.lastPrice(market.id)
        let change = market.prevDayPx > 0 && px > 0 ? px / market.prevDayPx - 1 : market.change24h
        VStack(spacing: 8) {
            // Row 1: price and 24h change on the left, market size and spread on the right.
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Fmt.price(px))
                        .font(.system(size: 26, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.pnl(change))
                        .contentTransition(.numericText())
                        .lineLimit(1).minimumScaleFactor(0.5)
                    HStack(spacing: 6) {
                        Text(Fmt.pct(change)).font(.subheadline.monospaced()).foregroundStyle(Color.pnl(change))
                        ConnectionDot(connected: model.wsConnected)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                HStack(spacing: 12) {
                    if !market.isSpot {
                        Button { oiInCoins.toggle() } label: {
                            Stat(title: L("Open interest"),
                                 value: oiInCoins ? "\(Fmt.compact(market.openInterest)) \(market.base)"
                                                  : Fmt.compactUsd(market.openInterestUsd),
                                 align: .trailing)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(L("Switches between USD and coins"))
                    }
                    Stat(title: L("24h volume"), value: Fmt.compactUsd(market.dayNtlVlm), align: .trailing)
                    if let s = model.topSpread, let mid = model.topMid, mid > 0 {
                        Stat(title: L("Spread"), value: Fmt.pct(s / mid, 3, signed: false), align: .trailing)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            // Row 2: mark, oracle and funding spread over the full width (no scrolling).
            if !market.isSpot {
                HStack(alignment: .top, spacing: 4) {
                    Stat(title: "Mark", value: Fmt.price(market.markPx))
                    Spacer(minLength: 4)
                    Stat(title: "Oracle", value: Fmt.price(market.oraclePx))
                    Spacer(minLength: 4)
                    Stat(title: L("Funding / countdown"),
                         value: "\(Fmt.pct(market.funding, 4)) · \(fundingCountdown)",
                         color: Color.pnl(market.funding))
                    Spacer(minLength: 4)
                    Stat(title: L("Funding APR"), value: Fmt.pct(market.fundingAnnual, 1),
                         color: Color.pnl(market.funding), align: .trailing)
                }
                .lineLimit(1)
            }
            if market.isHip3 { Hip3Banner(market: market) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .onReceive(timer) { now = $0 }
    }

    private var secondsToFunding: Int {
        let s = Int(now.timeIntervalSince1970)
        return 3600 - s % 3600
    }

    /// Funding is hourly, so minutes:seconds is enough (keeps the row from scrolling).
    private var fundingCountdown: String {
        let s = secondsToFunding
        return String(format: "%02d:%02d", s / 60 % 60, s % 60)
    }
}

extension AppModel {
    func chartLines(_ m: Market) -> [PriceLine] {
        let s = chartLineSettings
        var lines: [PriceLine] = []
        func label(_ text: String) -> String { s.labels ? text : "" }
        if let p = position(m.id) {
            if s.position {
                lines.append(PriceLine(price: p.entryPx, color: p.isLong ? .hlGreen : .hlRed,
                                       label: label("\(p.isLong ? L("Long") : L("Short")) \(Fmt.num(p.size, m.szDecimals)) · \(Fmt.signedUsd(p.unrealizedPnl))")))
            }
            if s.liquidation, let liq = p.liquidationPx {
                lines.append(PriceLine(price: liq, color: Color.hlOrange, label: label(L("Liquidation"))))
            }
        }
        if s.orders {
            for o in orders(for: m.id) {
                let px = o.isTrigger ? o.triggerPx : o.limitPx
                lines.append(PriceLine(price: px, color: o.isBuy ? .hlGreen.opacity(0.8) : .hlRed.opacity(0.8),
                                       label: label("\(o.typeTitle) \(Fmt.num(o.sz, m.szDecimals))")))
            }
        }
        if s.alerts {
            for a in alerts where a.coin == m.id {
                lines.append(PriceLine(price: a.price, color: Color.hlYellow,
                                       label: label(s.alertPrices ? "🔔 \(Fmt.price(a.price))" : "🔔"),
                                       onAxis: s.alertPrices))
            }
        }
        return lines
    }
}


/// The order form publishes its primary action here so the button can be pinned above the tab bar.
@Observable
final class OrderBarState {
    var title = ""
    var isBuy = true
    var busy = false
    var enabled = false
    var detail = ""
    var submit: () -> Void = {}
}

/// Pinned "Long / Short" button at the bottom of the trade screen. While the keyboard is up it sits right
/// above it with a Done button beside it (instead of the system's floating Done, which covered it).
struct OrderActionBar: View {
    let bar: OrderBarState
    /// Under the order form's column in landscape instead of across the screen.
    var inColumn = false

    var body: some View {
        VStack(spacing: 4) {
            if !bar.detail.isEmpty {
                Text(bar.detail).font(.caption2.monospacedDigit()).foregroundStyle(Color.hlMuted)
            }
            KeyboardDoneRow {
                PrimaryButton(title: bar.title, color: bar.isBuy ? .hlGreen : .hlRed, busy: bar.busy, disabled: !bar.enabled) {
                    bar.submit()
                }
            }
        }
        .padding(.horizontal, inColumn ? 0 : 12)
        .padding(.top, inColumn ? 6 : 8)
        .padding(.bottom, inColumn ? 0 : 6)
        // Solid enough that content scrolling under it doesn't look cut in half.
        .background(Color.hlBg.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(Color.hlMuted.opacity(0.2)).frame(height: 0.5) }
    }
}
