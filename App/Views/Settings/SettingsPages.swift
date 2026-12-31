import SwiftUI
import HyperCore

/// Screens opened from Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance, orders, notifications, security, connection, performance, alerts
    var id: String { rawValue }

    /// The rows of the main screen; the alerts open from the notifications.
    static let listed: [SettingsPage] = [.appearance, .orders, .notifications, .security, .connection, .performance]

    var title: String {
        switch self {
        case .appearance: return L("Appearance")
        case .orders: return L("Orders")
        case .notifications: return L("Notifications")
        case .security: return L("Security")
        case .connection: return L("Connection")
        case .performance: return L("Performance")
        case .alerts: return L("Price alerts")
        }
    }

    var icon: String {
        switch self {
        case .appearance: return "paintpalette"
        case .orders: return "slider.horizontal.3"
        case .notifications: return "bell"
        case .security: return "lock.shield"
        case .connection: return "antenna.radiowaves.left.and.right"
        case .performance: return "speedometer"
        case .alerts: return "bell.badge"
        }
    }
}

struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        if page == .alerts {
            AlertsView()
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    switch page {
                    case .appearance: AppearancePage()
                    case .orders: OrdersPage()
                    case .notifications: NotificationsPage()
                    case .security: SecurityPage()
                    case .connection: ConnectionPage()
                    case .performance: PerformancePage()
                    case .alerts: EmptyView()
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(12)
            }
            .themedBackground()
            .screenBar(page.title)
        }
    }
}

// MARK: - Pages

private struct AppearancePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard(title: L("Theme")) { ThemeGrid().padding(.vertical, 12) }
        RowCard(title: L("Trade screen layout"),
                note: L("Turn the phone sideways for the landscape layout: chart, positions, order book and order form on one screen.")) {
            VStack(alignment: .leading, spacing: 12) {
                LayoutGrid()
                Text(model.tradeLayout.help).font(.caption).foregroundStyle(Color.hlMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
        }
        RowCard(title: L("Language")) {
            Picker(L("Language"), selection: $model.language) {
                ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 10)
        }
    }
}

private struct OrdersPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Market order slippage")).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(Fmt.pct(model.slippage, 1, signed: false)).font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.hlAccent)
                }
                Slider(value: $model.slippage, in: 0.001...0.1, step: 0.001)
                    .accessibilityLabel(L("Market order slippage"))
                Text(L("A market order on Hyperliquid is an IOC limit at the best price ± slippage.") + " " + L("Closing positions uses at least 8%, market TP/SL 10%."))
                    .font(.caption).foregroundStyle(Color.hlMuted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
        }
        RowCard {
            ToggleRow(title: L("Confirm orders"), note: L("Shows a summary before an order is sent."), isOn: $model.confirmOrders)
            ToggleRow(title: L("Haptics"), isOn: $model.haptics)
        }
    }
}

private struct NotificationsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard(title: L("Fills")) {
            ToggleRow(title: L("Message in the app"), isOn: $model.fillToasts)
            ToggleRow(title: L("Sound"), isOn: $model.fillSound)
            ToggleRow(title: L("Notify in the background"),
                      note: L("Only until iOS suspends the app, usually soon after you leave it."),
                      isOn: Binding(
                        get: { model.backgroundFillAlerts },
                        set: { on in
                            if on { Task { model.backgroundFillAlerts = await FillAlerts.requestPermission() } }
                            else { model.backgroundFillAlerts = false }
                        }))
        }
        RowCard {
            NavigationLink(value: SettingsPage.alerts) {
                SettingsRow(icon: SettingsPage.alerts.icon, title: SettingsPage.alerts.title,
                            value: model.alerts.isEmpty ? nil : "\(model.alerts.count)")
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SecurityPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard(note: L("Keys are stored in the Keychain on this device only.")) {
            ToggleRow(title: L("{0} lock", Biometrics.name), note: L("Asks for it every time the app opens."), isOn: Binding(
                get: { model.biometricLock },
                set: { v in
                    Task {
                        if await Biometrics.authenticate(reason: v ? L("Enable lock") : L("Disable lock")) {
                            model.biometricLock = v
                        }
                    }
                }))
                .disabled(!Biometrics.available)
            ToggleRow(title: L("Certificate pinning"),
                      note: L("Connections to api.hyperliquid.xyz are accepted only with a certificate from the CAs Hyperliquid uses, so a certificate installed on the phone or by the network cannot intercept them. Turn off only if the app cannot connect on a network you trust."),
                      isOn: $model.certPinning)
        }
    }
}

private struct ConnectionPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard(title: L("Network")) {
            Picker(L("Network"), selection: $model.network) {
                ForEach(HLNetwork.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 10)
        }
        RowCard(title: L("Live data")) {
            HStack(spacing: 6) {
                Text("WebSocket").font(.subheadline.weight(.medium))
                Spacer()
                ConnectionDot(connected: model.wsConnected)
                Text(model.wsConnected ? L("connected") : L("offline")).font(.subheadline).foregroundStyle(Color.hlMuted)
            }
            if !model.wsConnected, let e = model.wsError {
                Text(e).font(.caption).foregroundStyle(Color.hlRed).padding(.vertical, 8)
            }
            SocketRatesRow().padding(.vertical, 8)
            Button { model.reconnectSocket() } label: {
                Text(L("Reconnect")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hlAccent)
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct PerformancePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RowCard {
            ToggleRow(title: L("Energy saving (experimental)"),
                      note: L("The order book, trades and candles stream only while the Trade tab is open; prices, the book and trades refresh about once a second, the chart countdown every 5 s. Orders, positions and fills stay live."),
                      isOn: $model.energySaving)
            ToggleRow(title: L("Performance overlay"),
                      note: L("Leave it off normally: measuring frame rate keeps the display refreshing."), isOn: $model.perfOverlay)
        }
        RowCard(title: L("Now"), note: L("CPU is the app's own load (100% = one core fully busy). Thermal state is the whole iPhone's.")) {
            PerfDetails().padding(.vertical, 12)
        }
    }
}

// MARK: - Parts

/// A card with rows and a line between them.
struct RowCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.caption).foregroundStyle(Color.hlMuted).padding(.leading, 4) }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        if row.id != rows.last?.id { Rectangle().fill(Color.hlMuted.opacity(0.15)).frame(height: 0.5) }
                    }
                }
            }
            .padding(.horizontal, 12)
            .themedCard()
            if let note {
                Text(note).font(.caption).foregroundStyle(Color.hlMuted).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Icon, title and the current value of what the row opens.
struct SettingsRow: View {
    let icon: String
    let title: String
    var value: String?
    var connected: Bool?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.hlAccent)
                .frame(width: 30, height: 30)
                .background(Color.hlAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
            Spacer(minLength: 8)
            if let connected { ConnectionDot(connected: connected) }
            if let value {
                Text(value).font(.subheadline).foregroundStyle(Color.hlMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Color.hlMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// A switch with what it does under its title.
struct ToggleRow: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium))
                if let note {
                    Text(note).font(.caption).foregroundStyle(Color.hlMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(.hlAccent)
        .padding(.vertical, 10)
    }
}

/// Trade screen layouts as small drawings.
private struct LayoutGrid: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            ForEach(TradeLayout.allCases) { l in
                let on = l == model.tradeLayout
                Button { model.tradeLayout = l } label: {
                    VStack(spacing: 5) {
                        drawing(l)
                            .padding(6)
                            .frame(maxWidth: .infinity).frame(height: 92)
                            .background(Color.hlBg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(on ? Color.hlAccent : Color.hlMuted.opacity(0.35), lineWidth: on ? 2 : 1)
                            }
                        Text(l.title)
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.hlAccent : Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func drawing(_ l: TradeLayout) -> some View {
        VStack(spacing: 3) {
            switch l {
            case .sheet:
                chart
                lines(2)
                form.frame(height: 26)
            case .tabs:
                HStack(spacing: 3) {
                    Capsule().fill(Color.hlAccent)
                    Capsule().fill(Color.hlMuted.opacity(0.35))
                }
                .frame(height: 6)
                chart
                lines(3)
            case .classic:
                chart.frame(height: 28)
                HStack(spacing: 3) {
                    form
                    lines(6)
                }
            case .combined:
                chart
                HStack(spacing: 3) {
                    lines(4)
                    lines(4)
                }
                block(Color.hlMuted.opacity(0.25)).frame(height: 8)
                block(Color.hlMuted.opacity(0.25)).frame(height: 8)
            }
        }
    }

    private var chart: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array([10.0, 16, 9, 18].enumerated()), id: \.offset) { i, h in
                RoundedRectangle(cornerRadius: 1).fill(i == 0 || i == 2 ? Color.hlRed : Color.hlGreen).frame(width: 4, height: h)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 4))
    }

    private var form: some View { block(Color.hlAccent.opacity(0.45)) }

    private func block(_ c: Color) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(c).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Rows of the order book or trades.
    private func lines(_ n: Int) -> some View {
        VStack(spacing: 3) {
            ForEach(0..<n, id: \.self) { i in
                Capsule().fill((i < n / 2 ? Color.hlRed : Color.hlGreen).opacity(0.45)).frame(height: 3)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
