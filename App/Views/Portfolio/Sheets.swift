import SwiftUI
import HyperCore

struct ClosePositionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let position: Position
    @State private var priceText = ""
    @State private var pct: Double = 1
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumField(title: L("Price"), text: $priceText) {
                        Button("Mid") { priceText = Fmt.input(model.mid(position.coin), Fmt.autoDecimals(model.mid(position.coin))) }
                            .font(.caption.bold())
                    }
                    VStack(alignment: .leading) {
                        Text(L("Amount: {0}% · {1}", Int(pct * 100), Fmt.num(position.size * pct, model.market(position.coin)?.szDecimals ?? 4)))
                            .font(.caption)
                        Slider(value: $pct, in: 0.05...1, step: 0.05)
                        PercentButtons(onSelect: { pct = $0 }, values: [0.25, 0.5, 0.75, 1])
                    }
                    // Without a price the position closes at market: counted at the mid price.
                    let mid = model.mid(position.coin)
                    let px: Double? = Fmt.isBlank(priceText) ? (mid > 0 ? mid : nil) : Fmt.parse(priceText)
                    let pnl = px.map { ($0 - position.entryPx) * position.size * pct * (position.isLong ? 1 : -1) }
                    LabeledContent(L("Expected PnL")) {
                        Text(pnl.map { Fmt.signedUsd($0) } ?? "—").foregroundStyle(Color.pnl(pnl ?? 0))
                    }
                } footer: {
                    Text(L("Reduce-only limit order to close. Leave the price empty to close at market."))
                }
            }
            .compactSheetForm()
            // Pinned under the form so it stays on screen.
            .safeAreaInset(edge: .bottom) {
                // Market only when the price is really empty; an unreadable price disables the button.
                let blank = Fmt.isBlank(priceText)
                PrimaryButton(title: blank ? L("Close at market") : L("Place limit"), color: position.isLong ? .hlRed : .hlGreen, busy: busy,
                              disabled: !blank && (Fmt.parse(priceText) ?? 0) <= 0) {
                    let limitPx = blank ? nil : (Fmt.parse(priceText) ?? 0)
                    busy = true
                    Task {
                        do {
                            let msg = try await model.closePosition(position, fraction: pct, limitPx: limitPx)
                            model.show(.success, msg)
                            dismiss()
                        } catch { model.show(.error, error.localizedDescription) }
                        busy = false
                    }
                }
                .sheetActionBar()
            }
            .navigationTitle(L("Close {0}", model.displayName(position.coin)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
        }
        .presentationDetents([.height(450)])
    }
}

struct TpslSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let position: Position
    @State private var tpText = ""
    @State private var slText = ""
    /// The orders shown in the fields when the sheet opened: clearing a field removes them.
    @State private var tpOrder: OpenOrder?
    @State private var slOrder: OpenOrder?
    @State private var busy = false

    var body: some View {
        let lev = Double(position.leverage)
        NavigationStack {
            Form {
                Section(L("Position")) {
                    LabeledContent(L("Entry"), value: Fmt.price(position.entryPx))
                    LabeledContent(L("Mark"), value: Fmt.price(position.markPx))
                    LabeledContent(L("Size"), value: Fmt.num(position.size, model.market(position.coin)?.szDecimals ?? 4))
                }
                Section {
                    NumField(title: L("Take profit"), text: $tpText, placeholder: L("price"))
                    roeButtons(isTp: true, lev: lev)
                    if let tp = Fmt.parse(tpText) { pnlLine(tp) }
                    NumField(title: L("Stop loss"), text: $slText, placeholder: L("price"))
                    roeButtons(isTp: false, lev: lev)
                    if let sl = Fmt.parse(slText) { pnlLine(sl) }
                } footer: {
                    Text(L("Orders for the whole position (market when triggered). Existing position TP/SL will be replaced; clear a field to remove it. Buttons set % ROE including leverage."))
                }
            }
            .compactSheetForm()
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: L("Save"), busy: busy) {
                    busy = true
                    Task {
                        do {
                            let msg = try await model.setPositionTpsl(position, tp: try value(tpText, had: tpOrder != nil, name: L("Take profit")),
                                                                      sl: try value(slText, had: slOrder != nil, name: L("Stop loss")),
                                                                      replacing: [tpOrder, slOrder].compactMap { $0 })
                            model.show(.success, msg)
                            dismiss()
                        } catch { model.show(.error, error.localizedDescription) }
                        busy = false
                    }
                }
                .sheetActionBar()
            }
            .navigationTitle("TP/SL \(model.displayName(position.coin))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
            .onAppear {
                let existing = model.openOrders.filter { $0.coin == position.coin && $0.isTrigger && $0.reduceOnly }
                func pick(_ prefix: String) -> OpenOrder? {
                    let kind = existing.filter { $0.orderType.hasPrefix(prefix) }
                    return kind.first(where: \.isPositionTpsl) ?? kind.first
                }
                let tp = pick("Take"), sl = pick("Stop")
                tpOrder = tp
                slOrder = sl
                if let tp { tpText = Fmt.input(tp.triggerPx, 8) }
                if let sl { slText = Fmt.input(sl.triggerPx, 8) }
            }
        }
    }

    /// Price of a field; an emptied one means "remove" (0) if there was an order, otherwise "not set" (nil).
    private func value(_ text: String, had: Bool, name: String) throws -> Double? {
        if Fmt.isBlank(text) { return had ? 0 : nil }
        guard let v = Fmt.parse(text), v > 0 else { throw HLError(L("Check the field “{0}”: it is not a valid number.", name)) }
        return v
    }

    private func roeButtons(isTp: Bool, lev: Double) -> some View {
        HStack {
            ForEach(isTp ? [10.0, 25, 50, 100] : [-5.0, -10, -25, -50], id: \.self) { roe in
                Button("\(roe > 0 ? "+" : "")\(Int(roe))%") {
                    let move = roe / 100 / lev * (position.isLong ? 1 : -1)
                    let px = position.entryPx * (1 + move)
                    let s = Fmt.input(px, Fmt.autoDecimals(px))
                    if isTp { tpText = s } else { slText = s }
                }
                .buttonStyle(.bordered).controlSize(.small)
                .tint(isTp ? .hlGreen : .hlRed)
            }
        }
    }

    private func pnlLine(_ px: Double) -> some View {
        let pnl = (px - position.entryPx) * position.size * (position.isLong ? 1 : -1)
        let roe = position.marginUsed > 0 ? pnl / position.marginUsed : 0
        return HStack {
            Text(L("PnL when triggered")).font(.caption).foregroundStyle(Color.hlMuted)
            Spacer()
            Text("\(Fmt.signedUsd(pnl)) (\(Fmt.pct(roe, 1)))").font(.caption.monospaced()).foregroundStyle(Color.pnl(pnl))
        }
    }
}

struct MarginSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let position: Position
    @State private var add = true
    @State private var amountText = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("", selection: $add) {
                    Text(L("Add")).tag(true)
                    Text(L("Remove")).tag(false)
                }
                .pickerStyle(.segmented)
                NumField(title: L("Amount $"), text: $amountText)
                LabeledContent(L("Current margin"), value: Fmt.usd(position.marginUsed))
                LabeledContent(L("Available"), value: Fmt.usd(model.market(position.coin).map { model.withdrawable(for: $0) } ?? model.withdrawableUSDC))
            }
            .compactSheetForm()
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: L("Apply"), busy: busy) {
                    guard let a = Fmt.parse(amountText), a > 0 else { return }
                    busy = true
                    Task {
                        do {
                            try await model.updateIsolatedMargin(position, deltaUsd: add ? a : -a)
                            model.show(.success, L("Margin updated"))
                            dismiss()
                        } catch { model.show(.error, error.localizedDescription) }
                        busy = false
                    }
                }
                .sheetActionBar()
            }
            .navigationTitle(L("Margin {0}", model.displayName(position.coin)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

struct ModifyOrderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let order: OpenOrder
    @State private var priceText = ""
    @State private var triggerText = ""
    @State private var sizeText = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if order.isTrigger { NumField(title: L("Trigger"), text: $triggerText) }
                if !order.orderType.contains("Market") || !order.isTrigger { NumField(title: L("Price"), text: $priceText) }
                NumField(title: L("Size"), text: $sizeText)
            }
            .compactSheetForm()
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: L("Modify order"), busy: busy,
                              disabled: [priceText, triggerText, sizeText].contains { !Fmt.isBlank($0) && (Fmt.parse($0) ?? 0) <= 0 }) {
                    busy = true
                    Task {
                        do {
                            let trig = Fmt.parse(triggerText)
                            var px = Fmt.parse(priceText) ?? order.limitPx
                            if order.isTrigger && order.orderType.contains("Market"), let t = trig, t > 0 {
                                // keep the slippage limit relative to the new trigger
                                px = order.triggerPx > 0 ? order.limitPx / order.triggerPx * t : t
                            }
                            try await model.modify(order, price: px, size: Fmt.parse(sizeText) ?? order.sz, trigger: trig)
                            model.show(.success, L("Order modified"))
                            dismiss()
                        } catch { model.show(.error, error.localizedDescription) }
                        busy = false
                    }
                }
                .sheetActionBar()
            }
            .navigationTitle(L("Modify order"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
            .onAppear {
                priceText = Fmt.input(order.limitPx, 8)
                triggerText = order.isTrigger ? Fmt.input(order.triggerPx, 8) : ""
                sizeText = Fmt.input(order.sz, 8)
            }
        }
        .presentationDetents([.medium])
    }
}

/// Trailing stop that closes a position (reduce-only), as "Set Trailing Stop" on app.hyperliquid.xyz.
struct TrailingStopSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let position: Position
    @State private var valueText = ""
    @State private var isPct = true
    @State private var activationOn = false
    @State private var activationText = ""
    @State private var busy = false

    var body: some View {
        let m = model.market(position.coin)
        NavigationStack {
            Form {
                Section {
                    LabeledContent(L("Position"), value: "\(position.isLong ? L("Long") : L("Short")) \(Fmt.num(position.size, m?.szDecimals ?? 4)) \(model.displayName(position.coin))")
                    NumField(title: L("Retracement"), text: $valueText, placeholder: isPct ? "1" : "") {
                        Button(isPct ? "%" : "USD") { isPct.toggle() }.font(.caption.bold())
                    }
                    if isPct {
                        HStack {
                            ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { p in
                                Button(Fmt.num(p, p < 1 ? 1 : 0) + "%") { valueText = Fmt.input(p, 1) }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                    Toggle(L("Activation price"), isOn: $activationOn)
                    if activationOn { NumField(title: L("Activation"), text: $activationText, placeholder: Fmt.price(model.mid(position.coin))) }
                } footer: {
                    Text(L("This will close the position once the price retraces by the amount set."))
                }
            }
            .compactSheetForm()
            .safeAreaInset(edge: .bottom) {
                    PrimaryButton(title: L("Set trailing stop"), color: position.isLong ? .hlRed : .hlGreen, busy: busy, disabled: m == nil || !model.canTrade) {
                        guard let m else { return }
                        var d = OrderDraft(market: m, isBuy: !position.isLong, type: .trailing, size: position.size)
                        d.reduceOnly = true
                        d.trailValue = Fmt.parse(valueText)
                        d.trailIsPct = isPct
                        d.trailActivation = activationOn ? (Fmt.parse(activationText) ?? 0) : nil
                        busy = true
                        Task {
                            do {
                                let msg = try await model.place(d)
                                model.show(.success, msg)
                                dismiss()
                            } catch { model.show(.error, error.localizedDescription) }
                            busy = false
                        }
                    }
                    .sheetActionBar()
            }
            .navigationTitle(L("Trailing stop"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } } }
        }
        .presentationDetents([.height(500)])
    }
}

extension View {
    /// Main button pinned at the bottom of a sheet (outside the scrolling form), with Done beside it while typing.
    func sheetActionBar() -> some View { modifier(SheetActionBar()) }

    /// A short form in a low sheet: no empty band under the title, sections close together.
    func compactSheetForm() -> some View {
        contentMargins(.top, 8, for: .scrollContent)
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
    }
}

private struct SheetActionBar: ViewModifier {
    func body(content: Content) -> some View {
        KeyboardDoneRow { content }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
    }
}
