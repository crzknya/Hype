import SwiftUI

/// See AppModel.tradeView.
struct TradeViewState {
    var dataTab = MarketDataTabs.Tab.book
    /// Tab of the account panel under the order form: 0 positions, 1 orders, 2 trades, 3 funding.
    var accountTab = 0
    /// The account tables show only the open market.
    var onlyThisCoin = false
}

/// Full-width tabs under the chart: order book, public trades, positions, orders and your own fills.
struct MarketDataTabs: View {
    @Environment(AppModel.self) private var model
    let market: Market
    let onExpand: (Int) -> Void
    enum Tab: Hashable { case book, trades, positions, orders, fills, funding }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 8) {
            // Tabs alone on their row (they scroll when they don't fit); the expand and filter buttons
            // live in each panel's own header so nothing overlaps the tabs.
            UnderlineTabs(items: [
                    .init(id: Tab.book, title: L("Book")),
                    .init(id: Tab.trades, title: L("Trades")),
                    .init(id: Tab.positions, title: L("Positions"), count: model.positions.count),
                    .init(id: Tab.orders, title: L("Orders"), count: model.openOrders.count),
                    .init(id: Tab.fills, title: L("Fills")),
                    .init(id: Tab.funding, title: L("Funding")),
                ], selection: $model.tradeView.dataTab, spacing: 12, fill: true)
            switch model.tradeView.dataTab {
            case .book: SideBySideBook(market: market, onExpand: { onExpand(0) })
            case .trades:
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Spacer()
                        TradeFilterMenu()
                        expandButton { onExpand(1) }
                    }
                    TradesPanel(market: market, limit: 30, wide: true)
                }
            case .positions: AccountPanel(coin: market.id, fixedTab: 0)
            case .orders: AccountPanel(coin: market.id, fixedTab: 1)
            case .fills: AccountPanel(coin: market.id, fixedTab: 2)
            case .funding: TradeFundingPanel(coin: market.id)
            }
        }
    }
}

/// Order book and public trades side by side. The rows share the height given to the view.
struct BookBesideTrades: View {
    let market: Market
    /// Price levels on each side of the book.
    let rows: Int
    let onExpand: (Int) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 4) {
                HStack(spacing: 2) {
                    Text(L("Book")).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    expandButton { onExpand(0) }
                }
                .panelTitle(height: 26)
                OrderBookPanel(market: market, rows: rows, fill: true)
            }
            VStack(spacing: 4) {
                TradesTitle { onExpand(1) }.panelTitle(height: 26)
                // As tall as the book: two rows a level, and one more for its middle row.
                TradesPanel(market: market, limit: rows * 2 + 1, besideBook: true, fill: true)
            }
        }
    }
}

/// Bids, asks and public trades in three columns, a level and a trade in each row, for the all-in-one layout.
/// The handle below sets the number of rows.
struct BookAndTrades: View {
    @Environment(AppModel.self) private var model
    let market: Market
    let onExpand: (Int) -> Void
    @AppStorage("allInOneRows") private var rows = 10
    @State private var dragStart: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                SideBySideBook(market: market, rows: rows, dense: true, onExpand: { onExpand(0) })
                VStack(spacing: 2) {
                    TradesTitle { onExpand(1) }.panelTitle(height: 24)
                    TradesPanel(market: market, limit: rows, dense: true)
                }
                .frame(width: 142)
            }
            handle
        }
    }

    private var handle: some View {
        GrabBar()
            .highPriorityGesture(
                // Global coordinates: the handle moves along with the rows it adds.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        let start = dragStart ?? rows
                        dragStart = start
                        // The exchange sends 20 levels a side.
                        let new = min(20, max(4, start + Int((v.translation.height / 16).rounded())))
                        if new != rows {
                            rows = new
                            Haptics.tap(enabled: model.haptics)
                        }
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel(L("Resize the order book"))
            .padding(.bottom, -TradeView.spacing)
    }
}

private struct TradesTitle: View {
    let onExpand: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(L("Trades")).font(.system(size: 14, weight: .semibold)).minimumScaleFactor(0.8)
            TradeFilterMenu()
            Spacer(minLength: 0)
            expandButton(onExpand)
        }
        .lineLimit(1)
    }
}

private extension View {
    /// Title row of the book or the trades: a fixed height and a line under it.
    func panelTitle(height: CGFloat) -> some View {
        frame(height: height)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.hlMuted.opacity(0.15)).frame(height: 0.5) }
    }
}

/// Full-screen button for the order book / trades panels.
func expandButton(_ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 12, weight: .medium))
            .frame(width: 30, height: 24)
            .contentShape(Rectangle())
    }
    .foregroundStyle(Color.hlMuted)
    .accessibilityLabel(L("Full screen"))
}

/// Funding payments on the trade screen, optionally only this market's.
struct TradeFundingPanel: View {
    @Environment(AppModel.self) private var model
    let coin: String

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Only {0}", model.displayName(coin)), isOn: $model.tradeView.onlyThisCoin).toggleStyle(CheckToggle()).font(.caption)
            if model.account == nil {
                EmptyState(text: L("Connect an account in Settings to see positions and trade"), icon: "person.crop.circle.badge.plus")
            } else {
                FundingSection(coin: model.tradeView.onlyThisCoin ? coin : nil)
            }
        }
    }
}

/// Full-width order book: bids on the left, asks on the right.
struct SideBySideBook: View {
    @Environment(AppModel.self) private var model
    let market: Market
    var rows = 12
    /// One title row instead of the headers, and lower rows.
    var dense = false
    var onExpand: (() -> Void)? = nil
    @State private var showUsd = false

    var body: some View {
        let bids = Array(model.book.bids.prefix(rows))
        let asks = Array(model.book.asks.prefix(rows))
        let bidCum = cumulative(bids), askCum = cumulative(asks)
        let maxCum = max(bidCum.last ?? 0, askCum.last ?? 0, 1e-12)
        let dec = market.priceDecimals(model.mid(market.id))
        VStack(spacing: dense ? 2 : 4) {
            if dense { titleRow } else { header(dec: dec) }
            HStack(alignment: .top, spacing: dense ? 4 : 6) {
                VStack(spacing: 1) {
                    ForEach(Array(bids.enumerated()), id: \.element.id) { i, l in
                        row(l, cum: bidCum[i], maxCum: maxCum, isBid: true, dec: dec)
                    }
                    ForEach(0..<max(0, rows - bids.count), id: \.self) { _ in Color.clear.frame(height: rowHeight) }
                }
                VStack(spacing: 1) {
                    ForEach(Array(asks.enumerated()), id: \.element.id) { i, l in
                        row(l, cum: askCum[i], maxCum: maxCum, isBid: false, dec: dec)
                    }
                    ForEach(0..<max(0, rows - asks.count), id: \.self) { _ in Color.clear.frame(height: rowHeight) }
                }
            }
            if bids.isEmpty && asks.isEmpty { ProgressView().padding() }
        }
    }

    private var rowHeight: CGFloat { dense ? 15 : 20 }

    private var titleRow: some View {
        HStack(spacing: 6) {
            groupingMenu {
                HStack(spacing: 6) {
                    Text(L("Book")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10)).foregroundStyle(Color.hlMuted)
                }
            }
            BookAgeBadge()
            Spacer(minLength: 0)
            Button { showUsd.toggle() } label: {
                Text(showUsd ? "USD" : market.base).font(.system(size: 11)).foregroundStyle(Color.hlMuted)
                    .frame(minWidth: 28, minHeight: 22, alignment: .trailing)
            }
            if let onExpand { expandButton(onExpand) }
        }
        .lineLimit(1)
        .panelTitle(height: 24)
    }

    @ViewBuilder
    private func header(dec: Int) -> some View {
        HStack {
            groupingMenu {
                Label(L("Grouping"), systemImage: "line.3.horizontal.decrease")
                    .labelStyle(.iconOnly)
                    .frame(width: 28, height: 22)
            }
            Spacer()
            if let mid = model.topMid {
                Text(Fmt.price(mid, decimals: dec)).font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                if let s = model.topSpread, mid > 0 {
                    Text(Fmt.pct(s / mid, 3, signed: false)).font(.system(size: 10)).foregroundStyle(Color.hlMuted)
                }
            }
            BookAgeBadge()
            Spacer()
            Button { showUsd.toggle() } label: {
                Text(showUsd ? "USD" : market.base).font(.system(size: 11, weight: .semibold))
                    .frame(minWidth: 28, minHeight: 22)
            }
            if let onExpand { expandButton(onExpand) }
        }
        .foregroundStyle(Color.hlMuted)
        HStack(spacing: 6) {
            Text(L("Bids")).foregroundStyle(Color.hlGreen).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("Asks")).foregroundStyle(Color.hlRed).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .semibold))
        if let imb = QuantMath.imbalance(model.book) {
            ImbalanceBar(bidShare: imb)
        }
    }

    private func groupingMenu(@ViewBuilder _ label: () -> some View) -> some View {
        @Bindable var model = model
        return Menu {
            Picker(L("Grouping"), selection: $model.bookSigFigs) {
                Text(L("No grouping")).tag(Int?.none)
                Text(L("5 digits")).tag(Int?.some(5))
                Text(L("4 digits")).tag(Int?.some(4))
                Text(L("3 digits")).tag(Int?.some(3))
                Text(L("2 digits")).tag(Int?.some(2))
            }
        } label: {
            label()
        }
    }

    private func cumulative(_ levels: [BookLevel]) -> [Double] {
        var acc = 0.0
        return levels.map { acc += $0.sz; return acc }
    }

    private func amount(_ l: BookLevel) -> String {
        showUsd ? Fmt.compact(l.sz * l.px) : Fmt.num(l.sz, min(market.szDecimals, 4))
    }

    private func row(_ l: BookLevel, cum: Double, maxCum: Double, isBid: Bool, dec: Int) -> some View {
        let color = isBid ? Color.hlGreen : Color.hlRed
        return GeometryReader { g in
            ZStack(alignment: isBid ? .trailing : .leading) {
                Rectangle().fill(color.opacity(0.14)).frame(width: g.size.width * CGFloat(cum / maxCum))
                HStack {
                    if isBid {
                        Text(amount(l))
                        Spacer(minLength: 4)
                        Text(Fmt.price(l.px, decimals: dec)).foregroundStyle(color)
                    } else {
                        Text(Fmt.price(l.px, decimals: dec)).foregroundStyle(color)
                        Spacer(minLength: 4)
                        Text(amount(l))
                    }
                }
                .padding(.horizontal, dense ? 1 : 4)
                .font(.system(size: dense ? 11 : 12, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(height: rowHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            model.pendingPrice = l.px
            Haptics.tap(enabled: model.haptics)
        }
    }
}

/// Order form in a sheet; at the half-height detent the chart and book stay usable behind it.
struct OrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @AppStorage(LandscapeTrade.formKey) private var landscapeForm = true
    let market: Market
    let isBuy: Bool
    @State private var bar = OrderBarState()
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            ScrollView {
                OrderFormView(market: market, bar: bar, initialBuy: isBuy, onPlaced: { dismiss() })
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { OrderActionBar(bar: bar) }
            .themedBackground()
            .navigationTitle(market.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } } }
        }
        .onChange(of: vSize) { _, size in
            // Turned sideways: the landscape layout has the form on screen, with the same fields.
            guard size == .compact, !PhoneTurn.sheetCovered else { return }
            landscapeForm = true
            dismiss()
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
    }
}


/// Shows "⚠ Ns" when the order-book ladder hasn't been refreshed for a while.
struct BookAgeBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let age = t.date.timeIntervalSince(model.bookReceivedAt)
            if model.bookReceivedAt != .distantPast && age > 3 {
                Text("⚠ \(Int(age))s").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.hlOrange)
            }
        }
    }
}


/// Order-book imbalance over the first 10 levels: bid share (green) vs. ask share (red).
struct ImbalanceBar: View {
    let bidShare: Double

    var body: some View {
        HStack(spacing: 6) {
            Text(Fmt.pct(bidShare, 0, signed: false)).foregroundStyle(Color.hlGreen)
            GeometryReader { g in
                HStack(spacing: 1) {
                    Rectangle().fill(Color.hlGreen.opacity(0.7)).frame(width: max(1, g.size.width * bidShare))
                    Rectangle().fill(Color.hlRed.opacity(0.7))
                }
                .clipShape(Capsule())
            }
            .frame(height: 4)
            Text(Fmt.pct(1 - bidShare, 0, signed: false)).foregroundStyle(Color.hlRed)
        }
        .font(.system(size: 9, weight: .semibold, design: .monospaced))
        .accessibilityLabel(L("Order book imbalance"))
    }
}
