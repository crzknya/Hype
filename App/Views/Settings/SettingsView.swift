import SwiftUI
import HyperCore

/// Accounts and, below them, the settings by topic with their current values.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var creatingAgent = false
    @State private var connectingWallet = false
    @State private var renewing: Account?
    @State private var pending: PendingConfirm?

    var body: some View {
        @Bindable var model = model
        // The path is kept in the model: a new theme or language rebuilds the screens.
        NavigationStack(path: $model.settingsPath) {
            ScrollView {
                Group {
                    if model.landscape {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 14) {
                                accounts
                                about
                            }
                            pages.padding(.top, 20)
                        }
                    } else {
                        VStack(spacing: 14) {
                            accounts
                            pages
                            about
                        }
                    }
                }
                .padding(12)
            }
            .themedBackground()
            .screenBar(L("Settings"), back: false)
            .navigationDestination(for: SettingsPage.self) { SettingsPageView(page: $0) }
            .sheet(isPresented: $adding) { AddAccountView() }
            .sheet(isPresented: $creatingAgent) { CreateAgentView() }
            .sheet(isPresented: $connectingWallet) { ConnectWalletView(renew: nil) }
            .sheet(item: $renewing) { ConnectWalletView(renew: $0) }
            .confirmDialog($pending)
        }
    }

    // MARK: Accounts

    private var accounts: some View {
        VStack(spacing: 10) {
            RowCard(title: L("Accounts")) {
                if model.accounts.isEmpty {
                    Text(L("Connect a wallet to trade, or add any address to watch it."))
                        .font(.subheadline).foregroundStyle(Color.hlMuted).padding(.vertical, 12)
                }
                ForEach(model.accounts) { accountRow($0) }
                if let a = model.account, a.kind == .wallet, a.privateKey == nil {
                    Button { renewing = a } label: {
                        Label(L("Enable trading for {0}", a.name), systemImage: "bolt.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.hlOrange)
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    addButton(L("Connect wallet"), "link") { connectingWallet = true }
                    addButton(L("Key or address"), "plus") { adding = true }
                }
                .padding(.vertical, 10)
            }
            if model.account?.kind == .wallet && model.walletPairing != nil {
                Card { WalletSessionSection() }
            }
        }
    }

    private func accountRow(_ a: Account) -> some View {
        let active = a.id == model.activeAccountId
        return HStack(spacing: 6) {
            Button { model.activeAccountId = a.id } label: {
                HStack(spacing: 10) {
                    Image(systemName: a.kind.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(active ? Color.hlOnAccent : Color.hlAccent)
                        .frame(width: 38, height: 38)
                        .background(active ? Color.hlAccent : Color.hlAccent.opacity(0.15), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                        Text("\(Address.short(a.address)) · \(kindTitle(a))\(a.vaultAddress.map { L(" · sub {0}", Address.short($0)) } ?? "")")
                            .font(.caption).foregroundStyle(Color.hlMuted).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 4)
                    if active {
                        Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(Color.hlAccent)
                    }
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            Menu {
                Button {
                    UIPasteboard.general.string = Address.checksum(a.address)
                    model.show(.success, L("Address copied"))
                } label: { Label(L("Copy address"), systemImage: "doc.on.doc") }
                // These act on the active account.
                if active && a.kind == .wallet {
                    if a.privateKey != nil {
                        Button { renewing = a } label: { Label(L("Renew trading key"), systemImage: "arrow.clockwise") }
                    }
                    Button { Task { await model.reconnectWallet() } } label: {
                        Label(L("Reconnect {0}", model.connectedWalletApp.title), systemImage: "link")
                    }
                    .disabled(model.walletPairing != nil)
                }
                if active && a.kind == .privateKey {
                    Button { creatingAgent = true } label: { Label(L("Create an API wallet from this account"), systemImage: "key") }
                }
                Button(role: .destructive) { askRemove(a) } label: { Label(L("Delete"), systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.hlMuted)
                    .frame(width: 34, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Actions for {0}", a.name))
        }
    }

    /// A connected wallet by its app's name.
    private func kindTitle(_ a: Account) -> String {
        guard a.kind == .wallet, let app = a.walletApp.flatMap(WalletApp.init(rawValue:)), app != .other else { return a.kind.title }
        return app.title
    }

    private func addButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Color.hlAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.hlAccent)
    }

    // MARK: Topics

    private var pages: some View {
        RowCard {
            ForEach(SettingsPage.listed) { p in
                NavigationLink(value: p) {
                    SettingsRow(icon: p.icon, title: p.title, value: value(p), connected: p == .connection ? model.wsConnected : nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-" + p.rawValue)
            }
        }
    }

    private func value(_ p: SettingsPage) -> String? {
        switch p {
        case .appearance: return model.theme.title
        case .orders: return L("slippage {0}", Fmt.pct(model.slippage, 1, signed: false))
        case .notifications: return model.fillToasts || model.fillSound || model.backgroundFillAlerts ? L("On") : L("Off")
        case .security: return model.biometricLock ? Biometrics.name : L("no lock")
        case .connection: return model.wsConnected ? model.network.title : L("offline")
        case .performance: return model.energySaving ? L("energy saving") : nil
        case .alerts: return nil
        }
    }

    private var about: some View {
        VStack(spacing: 3) {
            Text("Hype \(BuildInfo.label)").textSelection(.enabled)
            Text(L("Unofficial client. Leveraged trading carries high risk."))
        }
        .font(.caption).foregroundStyle(Color.hlMuted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private func askRemove(_ a: Account) {
        let msg = a.kind == .watch ? L("The account will be removed from the app.")
                                   : L("The account and its key will be deleted from this device. Make sure you have a backup of the key if you need it.")
        pending = PendingConfirm(title: L("Delete account “{0}”?", a.name), message: msg, button: L("Delete")) {
            model.removeAccount(a)
        }
    }
}

struct AddAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Account.Kind = .agent
    @State private var riskAccepted = false
    @State private var name = ""
    @State private var address = ""
    @State private var key = ""
    @State private var vault = ""
    @State private var checking = false
    @State private var warning: String?
    @State private var forceSave = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Type"), selection: $kind) {
                        ForEach(Account.Kind.allCases.filter { $0 != .wallet }) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: { Text(kindHelp) }

                if kind == .agent {
                    Link(destination: URL(string: "https://app.hyperliquid.xyz/API")!) {
                        Label(L("Create an API wallet (app.hyperliquid.xyz/API)"), systemImage: "arrow.up.right.square")
                    }
                }

                if kind == .privateKey {
                    Section {
                        Label(L("Not recommended. This stores your main wallet key on the phone: anyone who gets it can withdraw everything, and app.hyperliquid.xyz never asks for it. Prefer Connect wallet (Rabby) or an API wallet, which cannot withdraw."),
                              systemImage: "exclamationmark.octagon.fill")
                            .font(.caption.bold()).foregroundStyle(Color.hlRed)
                        Toggle(L("I understand the risk"), isOn: $riskAccepted)
                    }
                }

                Section {
                    TextField(L("Name (e.g. Main)"), text: $name)
                    if kind != .privateKey {
                        HStack {
                            TextField(L("Main wallet address 0x…"), text: $address)
                                .font(.system(.body, design: .monospaced))
                                .autocorrectionDisabled().textInputAutocapitalization(.never)
                            pasteButton { address = $0 }
                        }
                    }
                    if kind != .watch {
                        HStack {
                            SecureField(kind == .agent ? L("API wallet private key") : L("Wallet private key"), text: $key)
                                .font(.system(.body, design: .monospaced))
                                .autocorrectionDisabled().textInputAutocapitalization(.never)
                            pasteButton { key = $0 }
                        }
                        if let derived = derivedAddress {
                            LabeledContent(kind == .agent ? L("API wallet address") : L("Address"), value: Address.short(derived))
                                .font(.caption)
                        }
                    }
                }

                if kind != .watch {
                    Section {
                        TextField(L("Sub-account/vault address (optional)"), text: $vault)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                    } footer: {
                        Text(L("If set, orders are sent on behalf of this sub-account or vault (you must be its owner/leader)."))
                    }
                }

                if let warning {
                    Section { Text(warning).font(.caption).foregroundStyle(Color.hlOrange) }
                }

                Section {
                    PrimaryButton(title: L("Save"), busy: checking, disabled: kind == .privateKey && !riskAccepted) { save() }
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(L("New account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
        }
    }

    private var kindHelp: String {
        switch kind {
        case .agent:
            return L("Create an API wallet at app.hyperliquid.xyz → More → API, tap Authorize and copy the private key. Enter your main wallet address and the API wallet key here. An API wallet can trade but cannot withdraw funds.")
        case .privateKey:
            return L("Full access including withdrawals and transfers. Use only if you understand the risks: the key is stored in the Keychain on this device.")
        case .watch:
            return L("View positions, orders and history of any address without trading.")
        case .wallet:
            return ""
        }
    }

    private var derivedAddress: String? {
        guard !key.isEmpty else { return nil }
        return try? HLWallet(privateKeyHex: key).address
    }

    private func pasteButton(_ set: @escaping (String) -> Void) -> some View {
        Button {
            if let s = UIPasteboard.general.string { set(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        } label: { Image(systemName: "doc.on.clipboard") }
        .buttonStyle(.borderless)
    }

    private func save() {
        warning = nil
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = vault.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !v.isEmpty && !Address.isValid(v) { warning = L("Invalid sub-account address"); return }
        switch kind {
        case .wallet:
            return
        case .watch:
            guard Address.isValid(addr) else { warning = L("Invalid address"); return }
            finish(Account(name: name.isEmpty ? L("Watch") : name, address: addr, kind: .watch), key: nil)
        case .privateKey:
            guard let w = try? HLWallet(privateKeyHex: k) else { warning = L("Invalid private key"); return }
            finish(Account(name: name.isEmpty ? L("Wallet") : name, address: w.address, kind: .privateKey,
                           signerAddress: w.address, vaultAddress: v.isEmpty ? nil : v), key: k)
        case .agent:
            guard Address.isValid(addr) else { warning = L("Invalid main wallet address"); return }
            guard let w = try? HLWallet(privateKeyHex: k) else { warning = L("Invalid API wallet private key"); return }
            if w.address == addr {
                warning = L("This is the main wallet key itself. Choose the “Private key” type or use an API wallet key.")
                return
            }
            checking = true
            Task {
                let approved = await model.isAgentApproved(user: addr, agent: w.address)
                checking = false
                let acc = Account(name: name.isEmpty ? "API" : name, address: addr, kind: .agent,
                                  signerAddress: w.address, vaultAddress: v.isEmpty ? nil : v)
                if approved == false && !forceSave {
                    warning = L("API wallet {0} is not approved for {1} on {2}. Check the address and network. Tap “Save” again to save anyway.", Address.short(w.address), Address.short(addr), model.network.title)
                    forceSave = true
                    return
                }
                finish(acc, key: k)
            }
        }
    }

    private func finish(_ a: Account, key: String?) {
        model.addAccount(a, key: key)
        model.show(.success, L("Account “{0}” added", a.name))
        dismiss()
    }
}

struct CreateAgentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = "hype-ios"
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("API wallet name"), text: $name)
                } footer: {
                    Text(L("A new key will be generated, approved with the main wallet signature and saved as a separate “API” account. After that you can remove the main key from the app: it is not needed for trading."))
                }
                PrimaryButton(title: L("Create and approve"), busy: busy) {
                    guard let main = model.account else { return }
                    busy = true
                    Task {
                        do {
                            let (addr, key) = try await model.createAgent(name: name)
                            model.addAccount(Account(name: "\(main.name) API", address: main.address, kind: .agent,
                                                     signerAddress: addr, vaultAddress: main.vaultAddress), key: key)
                            model.show(.success, L("API wallet {0} created", Address.short(addr)))
                            dismiss()
                        } catch {
                            model.show(.error, error.localizedDescription)
                        }
                        busy = false
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(L("New API wallet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
        }
    }
}

struct ReferralSection: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""
    @State private var busy = false
    @State private var referredBy: String?
    @State private var volume: Double?
    @State private var result: String?
    @State private var failed = false

    var body: some View {
        Section {
            if model.account == nil {
                Text(L("Add an account first: the code is applied to a specific wallet.")).font(.caption).foregroundStyle(Color.hlMuted)
            } else if let referredBy {
                LabeledContent(L("Referred by"), value: referredBy)
            } else {
                HStack {
                    TextField(L("Referral code"), text: $code)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    Button {
                        if let s = UIPasteboard.general.string { code = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    } label: { Image(systemName: "doc.on.clipboard") }
                    .buttonStyle(.borderless)
                }
                Button {
                    apply()
                } label: {
                    if busy { ProgressView() } else { Text(L("Apply code")) }
                }
                .disabled(busy || code.isEmpty || !model.canTrade)
            }
            if let volume {
                LabeledContent(L("Trading volume"), value: Fmt.usd(volume, 0))
            }
            if let result {
                Text(result).font(.caption).foregroundStyle(failed ? Color.hlRed : Color.hlGreen)
            }
        } header: {
            Text(L("Referral"))
        } footer: {
            Text(L("Sends the setReferrer action to the exchange and shows its reply. The exchange may reject codes after the account's volume threshold."))
        }
        .task(id: model.activeAccountId) { await load() }
    }

    private func load() async {
        result = nil
        guard let r = await model.fetchReferral() else { return }
        referredBy = r.referredBy
        volume = r.volume
    }

    private func apply() {
        hideKeyboard()
        busy = true
        Task {
            do {
                let entered = code.trimmingCharacters(in: .whitespacesAndNewlines)
                try await model.setReferrer(code: entered)
                await load()
                // The exchange may accept the request but record no code (e.g. above the volume threshold).
                if let rb = referredBy, rb.caseInsensitiveCompare(entered) == .orderedSame {
                    failed = false
                    result = L("Code applied")
                    Haptics.success(enabled: model.haptics)
                } else {
                    failed = true
                    result = L("The exchange accepted the request but did not apply the code (recorded: {0}).", referredBy ?? "—")
                    Haptics.error(enabled: model.haptics)
                }
            } catch {
                failed = true
                result = L("Exchange reply: {0}", error.localizedDescription)
                Haptics.error(enabled: model.haptics)
            }
            busy = false
        }
    }
}


/// Live WebSocket message rates per channel (to compare with app.hyperliquid.xyz).
struct SocketRatesRow: View {
    @Environment(AppModel.self) private var model
    @State private var previous: [String: Int] = [:]
    @State private var text = "…"

    var body: some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(Color.hlMuted)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    let (now, line) = model.socketRates(previous: previous, seconds: 3)
                    previous = now
                    text = line
                }
            }
    }
}

/// Floating CPU / memory / FPS / thermal readout.
struct PerfOverlay: View {
    @State private var perf = PerfMonitor.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text("CPU \(Int(perf.cpu))% · \(Int(perf.memoryMB)) MB")
            Text("\(perf.fps) fps · \(perf.thermalTitle)")
            Text(L("chart {0}/s · ws {1}/s", perf.chartDrawsPerSec, perf.messagesPerSec))
        }
        .font(.system(size: 9, weight: .semibold, design: .monospaced))
        .foregroundStyle(perf.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue || perf.cpu > 60 ? Color.hlRed : Color.hlInk)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
        .onAppear { perf.start() }
        .onDisappear { perf.stop() }
    }
}

/// Live numbers in Settings (sampled only while this screen is open).
struct PerfDetails: View {
    @State private var perf = PerfMonitor.shared

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                cell(L("CPU (app)"), "\(Int(perf.cpu))%")
                cell(L("Memory"), "\(Int(perf.memoryMB)) MB")
                cell(L("Frame rate"), "\(perf.fps) fps")
            }
            GridRow {
                cell(L("Thermal state"), perf.thermalTitle)
                cell(L("Chart redraws"), "\(perf.chartDrawsPerSec)/s")
                cell(L("WebSocket messages"), "\(perf.messagesPerSec)/s")
            }
        }
        .onAppear { perf.start() }
        .onDisappear { perf.stop() }
    }

    private func cell(_ title: String, _ value: String) -> some View {
        Stat(title: title, value: value).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Themes as small previews: background, card, a few candles and the accent color.
struct ThemeGrid: View {
    @Environment(AppModel.self) private var model
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: model.landscape ? 7 : 4)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(AppTheme.allCases) { t in
                Button {
                    if t != model.theme { model.theme = t }
                } label: {
                    VStack(spacing: 5) {
                        preview(t.palette, selected: t == model.theme)
                        Text(t.title)
                            .font(.system(size: 11, weight: t == model.theme ? .semibold : .regular))
                            .foregroundStyle(t == model.theme ? Color.hlAccent : Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(t == model.theme ? .isSelected : [])
            }
        }
    }

    private func preview(_ c: ThemePalette, selected: Bool) -> some View {
        VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array([12.0, 18, 10, 22].enumerated()), id: \.offset) { i, h in
                    RoundedRectangle(cornerRadius: 1).fill(i == 0 || i == 2 ? c.red : c.green).frame(width: 5, height: h)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(c.card, in: RoundedRectangle(cornerRadius: 5))
            Capsule().fill(c.accent).frame(height: 6)
        }
        .padding(6)
        .background(c.bg, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Color.hlAccent : Color.hlMuted.opacity(0.35), lineWidth: selected ? 2 : 1)
        }
    }
}
