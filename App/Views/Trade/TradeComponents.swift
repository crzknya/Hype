import SwiftUI

/// See AppModel.tradeView.
struct TradeViewState {
    var dataTab = MarketDataTabs.Tab.book
    /// Tab of the account panel under the order form: 0 positions, 1 orders, 2 trades.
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

/// Order book and public trades side by side, row by row.
struct BookBesideTrades: View {
    let market: Market
    /// Price levels on each side of the book.
    let rows: Int
    /// The rows share the height given to the view.
    var fill = false
    let onExpand: (Int) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 4) {
                title(L("Book")) { expandButton { onExpand(0) } }
                OrderBookPanel(market: market, rows: rows, fill: fill)
            }
            VStack(spacing: 4) {
                title(L("Trades")) {
                    TradeFilterMenu()
                    expandButton { onExpand(1) }
                }
                // As tall as the book: two rows a level, and one more for its middle row.
                TradesPanel(market: market, limit: rows * 2 + 1, besideBook: true, fill: fill)
            }
        }
    }

    private func title(_ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 2) {
            Text(text).font(.system(size: 14, weight: .semibold))
            Spacer()
            buttons()
        }
        .frame(height: 26)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.hlMuted.opacity(0.15)).frame(height: 0.5) }
    }
}

/// The same with a handle below that sets the number of price levels.
struct BookAndTrades: View {
    @Environment(AppModel.self) private var model
    let market: Market
    let onExpand: (Int) -> Void
    @AppStorage("bookTradesRows") private var rows = 4
    @State private var dragStart: Int?

    var body: some View {
        VStack(spacing: 2) {
            BookBesideTrades(market: market, rows: rows, onExpand: onExpand)
            handle
        }
    }

    private var handle: some View {
        GrabBar(height: 16)
            .highPriorityGesture(
                // Global coordinates: the handle moves along with the rows it adds.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        let start = dragStart ?? rows
                        dragStart = start
                        // A level more is a row of 18 points on both sides.
                        let new = min(15, max(3, start + Int((v.translation.height / 36).rounded())))
                        if new != rows {
                            rows = new
                            Haptics.tap(enabled: model.haptics)
                        }
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel(L("Resize the order book"))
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
    var onExpand: (() -> Void)? = nil
    @State private var showUsd = false

    var body: some View {
        @Bindable var model = model
        let bids = Array(model.book.bids.prefix(rows))
        let asks = Array(model.book.asks.prefix(rows))
        let bidCum = cumulative(bids), askCum = cumulative(asks)
        let maxCum = max(bidCum.last ?? 0, askCum.last ?? 0, 1e-12)
        let dec = market.priceDecimals(model.mid(market.id))
        VStack(spacing: 4) {
            HStack {
                Menu {
                    Picker(L("Grouping"), selection: $model.bookSigFigs) {
                        Text(L("No grouping")).tag(Int?.none)
                        Text(L("5 digits")).tag(Int?.some(5))
                        Text(L("4 digits")).tag(Int?.some(4))
                        Text(L("3 digits")).tag(Int?.some(3))
                        Text(L("2 digits")).tag(Int?.some(2))
                    }
                } label: {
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
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 1) {
                    ForEach(Array(bids.enumerated()), id: \.element.id) { i, l in
                        row(l, cum: bidCum[i], maxCum: maxCum, isBid: true, dec: dec)
                    }
                    ForEach(0..<max(0, rows - bids.count), id: \.self) { _ in Color.clear.frame(height: 20) }
                }
                VStack(spacing: 1) {
                    ForEach(Array(asks.enumerated()), id: \.element.id) { i, l in
                        row(l, cum: askCum[i], maxCum: maxCum, isBid: false, dec: dec)
                    }
                    ForEach(0..<max(0, rows - asks.count), id: \.self) { _ in Color.clear.frame(height: 20) }
                }
            }
            if bids.isEmpty && asks.isEmpty { ProgressView().padding() }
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
                .padding(.horizontal, 4)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(height: 20)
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
