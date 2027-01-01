import SwiftUI

/// Candle chart bound to the app model (selected market, interval, indicators).
struct PriceChartView: View {
    @Environment(AppModel.self) private var model
    let market: Market
    var inScrollingPage = false
    /// The trade screen's chart keeps its scroll position when the phone turns; the full-screen one starts anew.
    var keepsPlace = true

    var body: some View {
        let key = "\(market.id)-\(model.interval.rawValue)"
        ZStack {
            CandleChart(candles: model.candles, lines: model.chartLines(market),
                        layers: model.chartLayers(),
                        events: model.chartEvents(market),
                        decimals: nil, showVolume: model.showVolume,
                        logScale: model.logScale, intervalSeconds: model.interval.seconds,
                        evenTime: model.interval.tradeSize == nil, progress: model.localBarProgress,
                        closeTime: { [iv = model.interval] t in iv.closeTime(openSeconds: t) },
                        onNeedHistory: { Task { await model.loadOlderCandles() } },
                        initialSpacing: model.chartSpacing,
                        onSpacingChange: { model.chartSpacing = $0 },
                        initialPlace: keepsPlace && model.chartPlace?.key == key ? model.chartPlace?.place : nil,
                        onPlaceChange: { if keepsPlace { model.chartPlace = (key, $0) } },
                        verticalSwipeScrollsPage: inScrollingPage,
                        clockInterval: model.energySaving ? 5 : 1,
                        onToggleLog: { model.logScale.toggle() },
                        drawing: drawingContext,
                        onToggleIndicator: { id in
                            if let i = model.indicators.firstIndex(where: { $0.id == id }) { model.indicators[i].visible.toggle() }
                        },
                        showLastPriceLine: model.chartLineSettings.lastPrice)
                .id(key)
            if model.candlesLoading && model.candles.isEmpty { ProgressView() }
            if model.interval.isLocal && model.candles.count < 8 {
                Text(L("These candles are built from live trades, so the chart starts from now and grows while the app is open."))
                    .font(.caption).foregroundStyle(Color.hlMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 60)
                    .allowsHitTesting(false)
            }
            DrawingOverlay(coin: market.id)
        }
        .onChange(of: market.id) { _, _ in model.selectedDrawingId = nil }
        .task(id: model.showsBuybacks(market)) {
            if model.showsBuybacks(market) { await model.refreshBuybackIfOld() }
        }
        .onChange(of: key) { _, _ in if keepsPlace { model.chartPlace = nil } }
    }

    /// Drawings of this market and the drawing panel state, for the chart.
    private var drawingContext: ChartDrawingContext {
        let coin = market.id
        return ChartDrawingContext(
            drawings: model.drawings(for: coin), tool: model.drawTool, selected: model.selectedDrawingId,
            magnet: model.magnet, hidden: model.drawingsHidden,
            commit: { model.updateDrawing($0, coin: coin) },
            select: { model.selectedDrawingId = $0 },
            toolDone: { model.drawTool = .cursor },
            pickTime: anchorPicker)
    }

    /// While an anchored VWAP waits for its start: a tap on the chart sets it.
    private var anchorPicker: ((Double) -> Void)? {
        guard let id = model.vwapAnchorPickId else { return nil }
        let model = model
        return { (t: Double) in
            if let i = model.indicators.firstIndex(where: { $0.id == id }) {
                model.indicators[i].anchor = t
                model.indicators[i].visible = true
                model.show(.success, L("VWAP anchored at {0}", Fmt.dateTime(Date(timeIntervalSince1970: t / 1000))))
            }
            model.vwapAnchorPickId = nil
        }
    }
}

/// Interval picker with indicator and full-screen buttons.
struct ChartToolbar: View {
    @Environment(AppModel.self) private var model
    /// Landscape full screen: closing and the market's name live in this row, there is no navigation bar.
    var title: String? = nil
    var onTitle: () -> Void = {}
    var onClose: (() -> Void)? = nil
    var onFullScreen: (() -> Void)? = nil
    var onIndicators: () -> Void
    @State private var showTimeframes = false

    /// User-chosen intervals plus the active one (if it is hidden).
    private var shownIntervals: [CandleInterval] {
        var list = model.visibleIntervals
        if !list.contains(model.interval) {
            list.append(model.interval)
            list.sort { $0.order < $1.order }
        }
        return list
    }

    var body: some View {
        VStack(spacing: 6) {
        HStack(spacing: 4) {
            if let onClose { CloseIconButton(action: onClose).padding(.leading, 10) }
            if let title {
                Button(action: onTitle) {
                    HStack(spacing: 3) {
                        Text(title).font(.system(size: 14, weight: .bold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.hlAccent)
                    .lineLimit(1).fixedSize()
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(L("Select market"))
                .padding(.leading, 6)
            }
            HStack(spacing: 2) {
                ForEach(shownIntervals) { iv in
                    Button { model.interval = iv } label: {
                        Text(iv.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(model.interval == iv ? Color.hlAccent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(model.interval == iv ? Color.hlAccent : Color.hlMuted)
                    }
                    .buttonStyle(.plain)
                }
                Button { showTimeframes = true } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 26)
                        .foregroundStyle(Color.hlMuted)
                }
            }
            .padding(.leading, 10)
            Button { withAnimation(.easeOut(duration: 0.15)) { model.showDrawPanel.toggle() } } label: {
                Image(systemName: "pencil.and.ruler").font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 28)
                    .background(model.showDrawPanel ? Color.hlAccent.opacity(0.2) : Color.hlCard2, in: RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityLabel(L("Drawing tools"))
            Button(action: onIndicators) {
                Image(systemName: "function").font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 28)
                    .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 6))
            }
            if let onFullScreen {
                Button(action: onFullScreen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 28)
                        .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(.trailing, 10)
        .foregroundStyle(Color.hlAccent)
            if model.showDrawPanel { DrawToolBar(coin: model.selectedCoin) }
        }
        .sheet(isPresented: $showTimeframes) {
            TimeframeSheet()
                .presentationDetents([.height(620), .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// Small ✕ for full-screen charts in landscape, where a navigation bar would take the height from the chart.
struct CloseIconButton: View {
    var height: CGFloat = 28
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                .frame(width: 36, height: height)
                .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: height > 30 ? 10 : 6))
                .foregroundStyle(Color.hlAccent)
                // Easier to hit than it looks.
                .padding(6)
                .contentShape(Rectangle())
                .padding(-6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Close"))
    }
}

/// Timeframe picker: choose the active timeframe and which ones live in the toolbar.
struct TimeframeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: vSize == .compact ? 9 : 5)
    }

    private enum SizeKind { case ticks, volume }
    @State private var adding: SizeKind?
    @State private var sizeText = ""

    private var tickIntervals: [CandleInterval] { withCustom(CandleInterval.tickPresets) }
    private var volumeIntervals: [CandleInterval] { withCustom(CandleInterval.volumePresets) }

    /// Presets and the user's own sizes of the same kind.
    private func withCustom(_ presets: [CandleInterval]) -> [CandleInterval] {
        let own = model.customIntervals.filter { iv in
            if case .ticks = iv, case .ticks = presets[0] { return true }
            if case .volume = iv, case .volume = presets[0] { return true }
            return false
        }
        return (presets + own.filter { !presets.contains($0) }).sorted { $0.order < $1.order }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(L("Timeframe")).font(.headline)
                    // In landscape a sheet covers the screen and cannot be swiped away.
                    if vSize == .compact {
                        Spacer()
                        CloseIconButton { dismiss() }
                    }
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(CandleInterval.timed) { choice($0) }
                }

                section(L("Ticks"), L("A candle closes after this many trades."), tickIntervals, .ticks)
                section(L("Volume, $"), L("A candle closes after this much is traded, in dollars."), volumeIntervals, .volume)
                if let paceText { Text(paceText).font(.caption).foregroundStyle(Color.hlMuted) }

                HStack {
                    Text(L("Show in toolbar")).font(.headline)
                    Spacer()
                    Button(L("Default")) { model.visibleIntervals = CandleInterval.quick }
                        .font(.caption.bold())
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(CandleInterval.timed + tickIntervals + volumeIntervals) { iv in
                        chip(iv.title, selected: model.visibleIntervals.contains(iv), check: true) {
                            model.toggleIntervalVisibility(iv)
                            Haptics.tap(enabled: model.haptics)
                        }
                    }
                }
                Text(L("Tap to add or remove timeframes from the toolbar. At least one stays."))
                    .font(.caption).foregroundStyle(Color.hlMuted)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.hlBg.ignoresSafeArea())
        .alert(adding == .volume ? L("Candle size in dollars") : L("Trades per candle"),
               isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }), presenting: adding) { kind in
            TextField(kind == .volume ? "5000" : "20", text: $sizeText).keyboardType(.numberPad)
            Button(L("Add")) { add(kind) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { _ in
            Text(paceText ?? L("A smaller size gives candles more often."))
        }
    }

    /// How busy the market is now, to pick a size that doesn't take forever.
    private var paceText: String? {
        model.tradePace().map {
            L("{0} now: about {1} trades and {2} per minute.", model.displayName(model.selectedCoin),
              Fmt.num($0.trades, $0.trades < 10 ? 1 : 0), Fmt.compactUsd($0.usd))
        }
    }

    private func section(_ title: String, _ note: String, _ list: [CandleInterval], _ kind: SizeKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(note).font(.caption).foregroundStyle(Color.hlMuted)
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(list) { iv in
                    if model.customIntervals.contains(iv) {
                        choice(iv).contextMenu {
                            Button(L("Delete"), systemImage: "trash", role: .destructive) { model.removeCustomInterval(iv) }
                        }
                    } else {
                        choice(iv)
                    }
                }
                chip("+", selected: false, check: false) { sizeText = ""; adding = kind }
                    .accessibilityLabel(L("Your own size"))
            }
        }
    }

    private func choice(_ iv: CandleInterval) -> some View {
        chip(iv.title, selected: model.interval == iv, check: false) {
            model.interval = iv
            dismiss()
        }
    }

    private func add(_ kind: SizeKind) {
        guard let n = Int(sizeText.filter(\.isNumber)), n > 0 else { return }
        func clamp(_ r: ClosedRange<Int>) -> Int { min(max(n, r.lowerBound), r.upperBound) }
        model.addCustomInterval(kind == .ticks ? .ticks(clamp(CandleInterval.tickSizes)) : .volume(clamp(CandleInterval.volumeSizes)))
        // The alert closes first; the sheet cannot close under it.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            dismiss()
        }
    }

    private func chip(_ title: String, selected: Bool, check: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if check {
                    Image(systemName: selected ? "checkmark" : "plus")
                        .font(.system(size: 9, weight: .bold))
                }
                Text(title).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .foregroundStyle(selected ? Color.hlAccent : Color.hlMuted)
            .background(selected ? Color.hlAccent.opacity(0.18) : Color.hlCard2, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.hlAccent.opacity(0.6) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct ChartScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let market: Market
    @State private var showIndicators = false
    @State private var showPicker = false
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        let landscape = vSize == .compact
        let px = model.lastPrice(market.id)
        let change = market.prevDayPx > 0 && px > 0 ? px / market.prevDayPx - 1 : market.change24h
        NavigationStack {
            VStack(spacing: landscape ? 4 : 8) {
                if !landscape {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Fmt.price(px)).font(.system(size: 22, weight: .bold, design: .monospaced)).foregroundStyle(Color.pnl(change))
                        Text(Fmt.pct(change)).font(.subheadline.monospaced()).foregroundStyle(Color.pnl(change))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                }
                ChartToolbar(title: landscape ? market.name : nil, onTitle: { showPicker = true },
                             onClose: landscape ? { dismiss() } : nil,
                             onIndicators: { showIndicators = true })
                    .padding(.top, landscape ? 8 : 0)
                PriceChartView(market: market, keepsPlace: false)
                    .padding(.horizontal, 6)
                    .padding(.bottom, landscape ? 2 : 6)
                if !landscape {
                    Text(L("Pinch to zoom · drag to scroll · long-press for crosshair"))
                        .font(.caption2).foregroundStyle(Color.hlMuted)
                        .padding(.bottom, 4)
                }
            }
            .themedBackground()
            // In landscape the height belongs to the chart; the price is on its scale.
            .screenBar(market.name, back: false, landscape: .hidden,
                       leading: { BarButton(icon: "xmark", label: L("Close")) { dismiss() } },
                       center: { MarketButton { showPicker = true } })
            .sheet(isPresented: $showIndicators) { IndicatorsSheet() }
            .sheet(isPresented: $showPicker) { MarketPickerSheet() }
        }
    }
}

struct IndicatorsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive
    @State private var editing: UUID?

    private var isEditing: Bool { editMode.isEditing }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    Toggle(L("Position entry"), isOn: $model.chartLineSettings.position)
                    Toggle(L("Liquidation"), isOn: $model.chartLineSettings.liquidation)
                    Toggle(L("Open orders"), isOn: $model.chartLineSettings.orders)
                    Toggle(L("Price alerts"), isOn: $model.chartLineSettings.alerts)
                    if model.chartLineSettings.alerts {
                        Toggle(L("Alert prices on the scale"), isOn: $model.chartLineSettings.alertPrices)
                    }
                    Toggle(L("Last price line"), isOn: $model.chartLineSettings.lastPrice)
                    if model.selectedMarket?.base == "HYPE" {
                        Toggle(L("HYPE buyback payouts"), isOn: $model.chartLineSettings.buybacks)
                    }
                    Toggle(L("Line labels"), isOn: $model.chartLineSettings.labels)
                } header: {
                    Text(L("Lines on chart"))
                } footer: {
                    Text(L("Line labels: the pills on the left (position size and PnL, order type, alert price). The price tag on the scale always stays."))
                }
                Section {
                    Toggle(L("Volume"), isOn: $model.showVolume)
                }
                Section {
                    ForEach(model.indicators) { cfg in
                        IndicatorRow(config: binding(for: cfg.id), showToggle: !isEditing) { editing = cfg.id }
                    }
                    .onDelete { model.indicators.remove(atOffsets: $0) }
                    .onMove { model.indicators.move(fromOffsets: $0, toOffset: $1) }
                    if model.indicators.isEmpty {
                        Text(L("No indicators")).foregroundStyle(Color.hlMuted)
                    }
                } header: {
                    Text(L("Indicators"))
                } footer: {
                    Text(L("Tap an indicator to change its settings. Swipe left to delete."))
                }
                if !isEditing {
                    Section {
                        // Grouped into submenus so every indicator fits on screen.
                        Menu {
                            ForEach(IndicatorGroup.allCases) { g in
                                Menu {
                                    ForEach(g.kinds) { k in
                                        Button(k.title) {
                                            let cfg = IndicatorConfig.make(k, color: model.indicators.count)
                                            model.indicators.append(cfg)
                                            editing = cfg.id
                                        }
                                    }
                                } label: {
                                    Label(g.title, systemImage: g.icon)
                                }
                            }
                        } label: {
                            Label(L("Add indicator"), systemImage: "plus.circle")
                        }
                        Button(L("Reset to defaults"), role: .destructive) {
                            model.indicators = IndicatorConfig.defaults
                            model.showVolume = true
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle(L("Indicators"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editing) { id in
                IndicatorEditor(config: binding(for: id))
            }
            // "Pick a candle on the chart": close the sheet so the chart can be tapped.
            .onChange(of: model.vwapAnchorPickId) { _, id in if id != nil { dismiss() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditing ? L("Finish") : L("Reorder")) {
                        withAnimation { editMode = isEditing ? .inactive : .active }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
    }
}

extension IndicatorsSheet {
    /// Binding looked up by id, so rows that SwiftUI re-renders right after a deletion
    /// never index past the end of the array (that crashed when deleting the last indicator).
    func binding(for id: UUID) -> Binding<IndicatorConfig> {
        Binding(
            get: { model.indicators.first { $0.id == id } ?? IndicatorConfig.make(.ema, color: 0) },
            set: { new in
                if let i = model.indicators.firstIndex(where: { $0.id == id }) { model.indicators[i] = new }
            })
    }
}

/// Indicator row: tapping the text opens the editor, the switch only toggles visibility.
private struct IndicatorRow: View {
    @Binding var config: IndicatorConfig
    let showToggle: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Circle().fill(IndicatorPalette.color(config.color)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(config.label).foregroundStyle(config.visible ? .primary : Color.hlMuted)
                    Text(config.kind.isPane ? L("Separate pane") : L("On price chart"))
                        .font(.caption2).foregroundStyle(Color.hlMuted)
                }
                Spacer(minLength: 0)
                if showToggle {
                    Image(systemName: "slider.horizontal.3").font(.caption).foregroundStyle(Color.hlMuted)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if showToggle { onOpen() } }
            if showToggle {
                Toggle("", isOn: $config.visible).labelsHidden()
            }
        }
    }
}

struct IndicatorEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var config: IndicatorConfig

    var body: some View {
        Form {
            Section {
                Toggle(L("Show"), isOn: $config.visible)
            }
            Section(L("Parameters")) {
                switch config.kind {
                case .ema, .sma:
                    Stepper(L("Period: {0}", config.p1), value: $config.p1, in: 1...500)
                    presets([9, 20, 21, 50, 100, 200]) { config.p1 = $0 }
                case .bollinger:
                    Stepper(L("Period: {0}", config.p1), value: $config.p1, in: 2...200)
                    Stepper(L("Std. deviation: {0}", Fmt.input(config.mult, 1)), value: $config.mult, in: 0.5...5, step: 0.1)
                case .vwap:
                    Picker(L("Start"), selection: Binding(
                        get: { config.anchor != nil },
                        set: { anchored in config.anchor = anchored ? (config.anchor ?? Date().addingTimeInterval(-86_400).timeIntervalSince1970 * 1000) : nil })) {
                        Text(L("Every day (UTC)")).tag(false)
                        Text(L("From a point")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    if let anchor = config.anchor {
                        DatePicker(L("From"), selection: Binding(
                            get: { Date(timeIntervalSince1970: anchor / 1000) },
                            set: { config.anchor = $0.timeIntervalSince1970 * 1000 }),
                                   in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        Button {
                            model.vwapAnchorPickId = config.id
                        } label: {
                            Label(L("Pick a candle on the chart"), systemImage: "hand.tap")
                        }
                        Toggle(L("±σ bands"), isOn: Binding(get: { config.p2 != 0 }, set: { config.p2 = $0 ? 1 : 0 }))
                        if config.p2 != 0 {
                            Stepper(L("Bands: ±{0} σ", Fmt.input(config.mult, 1)), value: $config.mult, in: 0.5...4, step: 0.5)
                        }
                        Text(L("Anchored VWAP: volume-weighted average price from the chosen candle on (e.g. a swing high or low, a news candle). Bands show volume-weighted standard deviations around it.")).font(.caption).foregroundStyle(Color.hlMuted)
                    } else {
                        Text(L("VWAP resets every day (UTC) on intraday timeframes.")).font(.caption).foregroundStyle(Color.hlMuted)
                    }
                case .rsi:
                    Stepper(L("Period: {0}", config.p1), value: $config.p1, in: 2...100)
                    Stepper(L("Overbought: {0}", Int(config.upper)), value: $config.upper, in: 50...95, step: 1)
                    Stepper(L("Oversold: {0}", Int(config.lower)), value: $config.lower, in: 5...50, step: 1)
                case .macd:
                    Stepper(L("Fast: {0}", config.p1), value: $config.p1, in: 2...100)
                    Stepper(L("Slow: {0}", config.p2), value: $config.p2, in: 3...200)
                    Stepper(L("Signal: {0}", config.p3), value: $config.p3, in: 2...100)
                case .realizedVol:
                    Stepper(L("Window: {0} bars", config.p1), value: $config.p1, in: 5...200)
                    Text(L("Standard deviation of log returns over the window, annualized (× √bars per year), in %.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .ewmaVol:
                    Stepper(L("Decay λ: {0}", Fmt.input(Double(config.p1) / 100, 2)), value: $config.p1, in: 80...99)
                    Text(L("RiskMetrics EWMA: recent moves weigh more (λ = 0.94 is the classic daily value). Annualized, in %.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .garchVol:
                    Stepper("α: \(Fmt.input(Double(config.p1) / 100, 2))", value: $config.p1, in: 1...30)
                    Stepper("β: \(Fmt.input(Double(config.p2) / 100, 2))", value: $config.p2, in: 50...97)
                    Text(L("GARCH(1,1): volatility reacts to shocks (α) and decays slowly (β) toward its long-run level. α + β must stay below 1. Annualized, in %.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .atr:
                    Stepper(L("Period: {0}", config.p1), value: $config.p1, in: 2...100)
                    Text(L("Average true range in price units — a common distance for stops (e.g. 1.5–2 × ATR).")).font(.caption).foregroundStyle(Color.hlMuted)
                case .zscore:
                    Stepper(L("Period: {0}", config.p1), value: $config.p1, in: 5...200)
                    Text(L("How many standard deviations the price is from its moving average. Beyond ±2 is stretched.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .momentum:
                    Stepper(L("Lookback: {0} bars", config.p1), value: $config.p1, in: 5...200)
                    Text(L("Time-series momentum: the move over the lookback divided by its usual size (volatility × √bars). Around ±1 is normal, beyond ±2 a strong trend.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .kalman:
                    Stepper(L("Smoothing: {0}", config.p1), value: $config.p1, in: 1...100)
                    Text(L("Kalman filter estimate of the price level: smoother than a moving average with less lag. Higher = smoother.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .liquidations:
                    Text(L("Positions closed by force on Binance, Bybit, OKX, Bitget and Gate, in USD. Up, green: shorts (S); down, red: longs (L). Hyperliquid's own liquidations are not included.")).font(.caption).foregroundStyle(Color.hlMuted)
                    flowSourceNote
                case .cvd, .spotCvd:
                    Toggle(L("Start over every day (UTC)"), isOn: Binding(get: { config.p1 != 0 }, set: { config.p1 = $0 ? 1 : 0 }))
                    Text(config.kind == .cvd
                         ? L("Running total of market buys minus market sells on Hyperliquid, in USD. Price up while CVD falls: the rise isn't driven by market buyers. The shape matters, not the number: it counts from the oldest loaded candle.")
                         : L("The same running total on the spot markets of Binance and Coinbase. If it rises with the price, real buying is behind the move, not only leverage.")).font(.caption).foregroundStyle(Color.hlMuted)
                    flowSourceNote
                case .highLow:
                    Toggle(L("Distance from the current price, %"), isOn: Binding(get: { config.p2 != 0 }, set: { config.p2 = $0 ? 1 : 0 }))
                    Text(L("Marks the highest high and the lowest low among the candles on screen; updates as you scroll and zoom.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .volumeProfile:
                    Stepper(L("Rows: {0}", config.p1), value: $config.p1, in: 10...200, step: 5)
                    Stepper(L("Value area: {0}%", Int(config.upper)), value: $config.upper, in: 50...95, step: 5)
                    Stepper(L("Width: {0}% of chart", config.p2), value: $config.p2, in: 10...60, step: 5)
                    Text(L("Volume by price for the candles on screen. POC is the level with the most volume; VAH/VAL bound the value area. Green: volume of rising candles, red: falling.")).font(.caption).foregroundStyle(Color.hlMuted)
                case .stochastic:
                    Stepper(L("%K period: {0}", config.p1), value: $config.p1, in: 2...100)
                    Stepper(L("%K smoothing: {0}", config.p2), value: $config.p2, in: 1...20)
                    Stepper(L("%D period: {0}", config.p3), value: $config.p3, in: 1...20)
                    Stepper(L("Overbought: {0}", Int(config.upper)), value: $config.upper, in: 50...95, step: 1)
                    Stepper(L("Oversold: {0}", Int(config.lower)), value: $config.lower, in: 5...50, step: 1)
                }
            }
            Section(L("Color")) {
                HStack(spacing: 10) {
                    ForEach(0..<IndicatorPalette.colors.count, id: \.self) { i in
                        Circle()
                            .fill(IndicatorPalette.color(i))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().stroke(Color.hlInk, lineWidth: config.color == i ? 2 : 0))
                            .onTapGesture { config.color = i }
                    }
                }
            }
        }
        .navigationTitle(config.label)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var flowSourceNote: some View {
        Text(L("Data from aggr.trade, a third-party server: larger coins only, updated every 30 seconds. While the indicator is on, the server sees your IP address and the market you view.")).font(.caption).foregroundStyle(Color.hlMuted)
    }

    private func presets(_ values: [Int], set: @escaping (Int) -> Void) -> some View {
        HStack {
            ForEach(values, id: \.self) { v in
                Button("\(v)") { set(v) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}
