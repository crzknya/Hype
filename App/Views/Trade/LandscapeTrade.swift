import SwiftUI

/// Trade screen turned sideways: chart with the account tables under it, order book, order form.
/// The book, the form and the tables can be hidden, which gives their space to the chart.
struct LandscapeTrade: View {
    static let formKey = "landscapeForm"

    @Environment(AppModel.self) private var model
    let market: Market
    let bar: OrderBarState
    let onPickMarket: () -> Void
    let onFullScreen: () -> Void
    let onIndicators: () -> Void
    let onDepth: (Int) -> Void

    @AppStorage("landscapeBook") private var showBook = true
    @AppStorage(LandscapeTrade.formKey) private var showForm = true
    /// Book and trades at the same time, in the space of the hidden order form.
    @AppStorage("landscapeBookTrades") private var bookAndTrades = false
    @AppStorage("landscapeTables") private var showTables = true
    @AppStorage("landscapeTablesHeight") private var tablesHeight = 112.0
    @AppStorage("landscapeTable") private var table: Table = .positions
    @State private var dragStart: Double?
    @State private var chartColumnHeight: CGFloat = 0
    @State private var trailingInset: CGFloat = 0
    @State private var cutoutOnLeft = false
    @State private var pageSize: CGSize = .zero
    @State private var keyboardHeight: CGFloat = 0

    enum Table: String { case positions, orders, fills, funding }

    /// Distance from the screen's edges that clears its rounded corners.
    private let edge: CGFloat = 14

    var body: some View {
        // The page keeps the full height of the screen while the keyboard is up; a geometry reader pins it to the top.
        GeometryReader { g in
            let height = max(g.size.height, pageSize.height)
            page(height: height)
                .frame(width: g.size.width, height: height, alignment: .top)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { s in
            if s.width != pageSize.width || s.height > pageSize.height { pageSize = s }
        }
        .ignoresSafeArea(.keyboard)
        .ignoresSafeArea(.container, edges: [.top, .bottom, .trailing])
        .background {
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingInset = $0 }
        }
        .persistentSystemOverlays(.hidden)
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications() }
        .onDisappear { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        .task { await followCutout() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            Task { await followCutout() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { followKeyboard($0) }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in
            FocusedField.keepVisible()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            FocusedField.keepVisible()
        }
    }

    private func page(height: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                LandscapeHeader(market: market, showBook: $showBook, showForm: $showForm,
                                bookAndTrades: $bookAndTrades, onPickMarket: onPickMarket)
                HStack(alignment: .top, spacing: 8) {
                    chartColumn
                    if showBook {
                        let both = bookAndTrades && !showForm
                        LandscapeBook(market: market, both: both, onDepth: onDepth)
                            .frame(width: both ? 314 : 150)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .padding(.vertical, edge)
            .frame(height: height)
            if showForm {
                // Only the order form makes room for the keyboard; the chart stays where it is.
                orderColumn
                    .frame(width: 240, height: max(120, height - keyboardHeight))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // The system keeps the same inset on both sides. The side without the cut-out only has round corners.
        .padding(.trailing, cutoutOnLeft ? min(trailingInset, 24) : trailingInset)
        .padding(.trailing, trailingInset > 0 ? 0 : 10)
    }

    private func followKeyboard(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        // The page reaches the bottom of the screen, so the keyboard covers this much of it.
        let covered = end.minY > 0 ? max(0, pageSize.height - end.minY) : 0
        withAnimation(.easeOut(duration: 0.25)) { keyboardHeight = covered }
    }

    /// The interface turns a moment after the phone does.
    private func followCutout() async {
        for delay in [0, 300, 900] {
            try? await Task.sleep(for: .milliseconds(delay))
            let left = PhoneTurn.cutoutOnLeft
            if left != cutoutOnLeft { withAnimation(.easeOut(duration: 0.2)) { cutoutOnLeft = left } }
        }
    }

    // MARK: Chart and tables

    private var chartColumn: some View {
        VStack(spacing: 4) {
            ChartToolbar(onFullScreen: onFullScreen, onIndicators: onIndicators)
                .padding(.horizontal, -10)
            PriceChartView(market: market)
                .frame(maxHeight: .infinity)
            tables
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chartColumnHeight = $0 }
    }

    /// Height of the open table: at least a row, and the chart keeps at least half of the column.
    private var shownTablesHeight: CGFloat {
        min(max(48, tablesHeight), max(48, chartColumnHeight * 0.5 - 44))
    }

    private var tables: some View {
        VStack(spacing: 4) {
            if showTables { handle }
            HStack(spacing: 8) {
                UnderlineTabs(items: [
                    .init(id: Table.positions, title: L("Positions"), count: model.positions.count),
                    .init(id: Table.orders, title: L("Orders"), count: model.openOrders.count),
                    .init(id: Table.fills, title: L("Fills")),
                    .init(id: Table.funding, title: L("Funding")),
                ], selection: Binding(get: { table }, set: { t in
                    table = t
                    if !showTables { showTables = true }
                }), spacing: 12)
                if !model.positions.isEmpty {
                    Text(Fmt.signedUsd(model.unrealizedPnl))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.pnl(model.unrealizedPnl))
                        .lineLimit(1).fixedSize()
                        .accessibilityLabel(L("Unrealized PnL") + " " + Fmt.signedUsd(model.unrealizedPnl))
                }
                Button { withAnimation(.easeOut(duration: 0.2)) { showTables.toggle() } } label: {
                    Image(systemName: showTables ? "chevron.down" : "chevron.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.hlMuted)
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showTables ? L("Hide the tables") : L("Show the tables"))
            }
            if showTables {
                ScrollView {
                    Group {
                        switch table {
                        case .positions: AccountPanel(coin: market.id, fixedTab: 0, compact: true)
                        case .orders: AccountPanel(coin: market.id, fixedTab: 1, compact: true)
                        case .fills: AccountPanel(coin: market.id, fixedTab: 2, compact: true)
                        case .funding: TradeFundingPanel(coin: market.id)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.hidden)
                .frame(height: shownTablesHeight)
            }
        }
    }

    /// Drag to share the height between the chart and the tables (persisted).
    private var handle: some View {
        ZStack {
            Color.clear.frame(height: 10)
            Capsule().fill(Color.hlMuted.opacity(0.28)).frame(width: 36, height: 4)
        }
        .frame(maxWidth: .infinity)
        // Easier to hit than it looks.
        .contentShape(Rectangle().inset(by: -6))
        .highPriorityGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    let start = dragStart ?? Double(shownTablesHeight)
                    dragStart = start
                    tablesHeight = min(max(48, start - v.translation.height), max(48, Double(chartColumnHeight) * 0.5 - 44))
                }
                .onEnded { _ in
                    dragStart = nil
                    Haptics.tap(enabled: model.haptics)
                }
        )
        .accessibilityLabel(L("Resize chart"))
    }

    // MARK: Order form

    private var orderColumn: some View {
        // One under the other, not the bar over the form: FocusedField counts everything inside the scroll view as visible.
        VStack(spacing: 0) {
            ScrollView {
                OrderFormView(market: market, bar: bar, dense: true)
                    .padding(.top, edge)
                    .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            OrderActionBar(bar: bar, inColumn: true)
                .padding(.bottom, keyboardHeight > 0 ? 6 : edge)
        }
    }
}

/// Market, price and its main figures in one row, with the switches for the book and the order form.
private struct LandscapeHeader: View {
    @Environment(AppModel.self) private var model
    let market: Market
    @Binding var showBook: Bool
    @Binding var showForm: Bool
    @Binding var bookAndTrades: Bool
    let onPickMarket: () -> Void

    var body: some View {
        let px = model.lastPrice(market.id)
        let change = market.prevDayPx > 0 && px > 0 ? px / market.prevDayPx - 1 : market.change24h
        let favorite = model.favorites.contains(market.id)
        HStack(spacing: 10) {
            Button { model.toggleFavorite(market.id) } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.system(size: 14))
                    .foregroundStyle(favorite ? Color.hlYellow : Color.hlMuted)
                    .frame(width: 26, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Favorites"))
            Button(action: onPickMarket) {
                HStack(spacing: 4) {
                    Text(market.name).font(.system(size: 16, weight: .bold))
                    if market.isSpot { Badge(text: "SPOT", color: Color.hlOrange) } else { Badge(text: "\(market.maxLeverage)x") }
                    if market.isHip3 { Badge(text: market.dex, color: Color.hlOrange) }
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.hlMuted)
                }
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Fmt.price(px)).font(.system(size: 18, weight: .bold, design: .monospaced))
                    .contentTransition(.numericText())
                Text(Fmt.pct(change)).font(.system(size: 12, weight: .medium, design: .monospaced))
            }
            .foregroundStyle(Color.pnl(change))
            .lineLimit(1)
            .fixedSize()
            ConnectionDot(connected: model.wsConnected)
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    if !market.isSpot {
                        TimelineView(.periodic(from: .now, by: 1)) { t in
                            figure(L("Funding"), "\(Fmt.pct(market.funding, 4)) · \(countdown(t.date))", color: Color.pnl(market.funding))
                        }
                    }
                    if let s = model.topSpread, let mid = model.topMid, mid > 0 {
                        figure(L("Spread"), Fmt.pct(s / mid, 3, signed: false))
                    }
                    if !market.isSpot { figure(L("Open interest"), Fmt.compactUsd(market.openInterestUsd)) }
                    figure(L("24h volume"), Fmt.compactUsd(market.dayNtlVlm))
                    if !market.isSpot {
                        figure("Mark", Fmt.price(market.markPx))
                        figure("Oracle", Fmt.price(market.oraclePx))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            HStack(spacing: 4) {
                if !showForm {
                    // Also brings the book back when it is hidden.
                    panelSwitch("rectangle.split.2x1", L("Order book and trades together"),
                                Binding(get: { showBook && bookAndTrades }, set: { on in
                                    bookAndTrades = on
                                    if on { showBook = true }
                                }))
                }
                panelSwitch("list.bullet.rectangle", L("Order book"), $showBook)
                panelSwitch("sidebar.right", L("Order form"), $showForm)
            }
        }
        .frame(height: 32)
    }

    private func figure(_ title: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(Color.hlMuted)
            Text(value).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(color)
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// Funding is hourly: minutes and seconds to the next full hour.
    private func countdown(_ now: Date) -> String {
        let s = 3600 - Int(now.timeIntervalSince1970) % 3600
        return String(format: "%02d:%02d", s / 60 % 60, s % 60)
    }

    private func panelSwitch(_ icon: String, _ title: String, _ on: Binding<Bool>) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { on.wrappedValue.toggle() } } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on.wrappedValue ? Color.hlAccent : Color.hlMuted)
                .frame(width: 32, height: 28)
                .background(on.wrappedValue ? Color.hlAccent.opacity(0.16) : Color.hlCard2, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
}

/// Order book or trades in a narrow column, or both side by side, with as many rows as the height holds.
private struct LandscapeBook: View {
    let market: Market
    let both: Bool
    let onDepth: (Int) -> Void
    @AppStorage("landscapeBookTab") private var tab = 0
    @State private var height: CGFloat = 0

    /// About 16.5 points a row; the titles, the header and the middle row take the rest. The rows then share
    /// the height exactly, so the columns end at the bottom of the page.
    private var rows: Int { min(20, max(3, Int(((height - (both ? 64 : 74)) / 33).rounded()))) }

    var body: some View {
        Group {
            if both { BookBesideTrades(market: market, rows: rows, fill: true, onExpand: onDepth) } else { tabs }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }

    private var tabs: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                UnderlineTabs(items: [.init(id: 0, title: L("Book")), .init(id: 1, title: L("Trades"))],
                              selection: $tab, spacing: 12)
                Button { onDepth(tab) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11))
                        .frame(width: 24, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hlMuted)
                .accessibilityLabel(L("Full screen"))
            }
            if tab == 0 {
                OrderBookPanel(market: market, rows: rows, fill: true)
            } else {
                HStack { TradeFilterMenu(); Spacer() }
                TradesPanel(market: market, limit: max(4, Int((height - 72) / 16)), fill: true)
            }
        }
    }
}

/// Scrolls the field being edited into view where the layout, not the system, makes room for the keyboard.
@MainActor
private enum FocusedField {
    private static var task: Task<Void, Never>?

    /// Looks a few times: the form shrinks a moment after the field gets the cursor, later on a busy phone.
    static func keepVisible() {
        task?.cancel()
        task = Task {
            for delay in [100, 250, 350, 500] {
                try? await Task.sleep(for: .milliseconds(delay))
                if Task.isCancelled { return }
                scrollIntoView()
            }
        }
    }

    private static func scrollIntoView() {
        guard let field = UIResponder.editing as? UIView else { return }
        var view = field.superview
        while let v = view, !(v is UIScrollView) { view = v.superview }
        guard let scroll = view as? UIScrollView else { return }
        // The box around the text and a little air.
        let wanted = field.convert(field.bounds, to: scroll).insetBy(dx: 0, dy: -14)
        let top = scroll.contentOffset.y + scroll.adjustedContentInset.top
        let bottom = scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset.bottom
        var y = scroll.contentOffset.y
        if wanted.maxY > bottom { y += wanted.maxY - bottom } else if wanted.minY < top { y -= top - wanted.minY }
        guard abs(y - scroll.contentOffset.y) > 1 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: max(-scroll.adjustedContentInset.top, y)), animated: true)
    }
}

private extension UIResponder {
    private static weak var captured: UIResponder?

    /// The first responder: the action goes to it when it has no target.
    static var editing: UIResponder? {
        captured = nil
        UIApplication.shared.sendAction(#selector(UIResponder.hlCapture), to: nil, from: nil, for: nil)
        return captured
    }

    @objc func hlCapture() { UIResponder.captured = self }
}
