import SwiftUI
import HyperCore

enum TransferKind: String, Identifiable {
    case classTransfer, withdraw, send, deposit
    var id: String { rawValue }
}

struct TransferSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kind: TransferKind
    @State private var amountText = ""
    @State private var fromAcc = "spot"
    @State private var toAcc = ""
    @State private var destination = ""
    @State private var tokenIndex = -1    // -1 = USDC (perp balance), otherwise spot token index
    @State private var fromSpot = false
    @State private var busy = false
    @State private var arbBalance: Double?
    @State private var depositHash: String?
    @State private var cctpRoute = true
    /// The route recommended by the exchange was applied (once: the user's choice must not be reset).
    @State private var routeApplied = false
    /// What the user has to do now during a deposit.
    @State private var depositStep: String?
    @State private var gasHype: Double?
    /// Last error, also shown under the button (a toast can be missed while the keyboard / sheet moves).
    @State private var lastError: String?
    @State private var walletLost = false
    @State private var walletUnanswered = false

    var body: some View {
        NavigationStack {
            Form {
                switch kind {
                case .classTransfer: classTransfer
                case .withdraw: withdraw
                case .send: send
                case .deposit: deposit
                }
                WalletSessionSection(lost: walletLost && !busy, unanswered: walletUnanswered && !busy)
                if model.activeSubAccount != nil && (kind == .withdraw || kind == .send) {
                    Section {
                        Label(L("You are trading as a sub-account. Switch back to the master account for withdrawals, sends and transfers; move funds with Sub-accounts → Transfer."),
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Color.hlOrange)
                    }
                }
                if kind != .deposit && !(model.account?.kind.canTransfer ?? false) {
                    Section {
                        Label(L("This operation is signed by the main wallet. An API wallet can only trade. Add an account with a private key or do it on app.hyperliquid.xyz."),
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Color.hlOrange)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } } }
            .keyboardDoneToolbar()
        }
        .task(id: model.account?.wcTopic) {
            walletLost = !model.walletReady(chainId: kind == .deposit ? HLBridge.arbitrumChainId : nil)
            walletUnanswered = false
        }
        // Closing the sheet gives up on a connection it was waiting for.
        .onDisappear { if model.walletPairing != nil { WalletConnectService.shared.cancelPairing() } }
    }

    private var title: String {
        switch kind {
        case .classTransfer: return L("Transfer Perp ⇄ Spot")
        case .withdraw: return L("Withdraw to Arbitrum")
        case .send: return L("Send")
        case .deposit: return L("Deposit")
        }
    }

    @ViewBuilder private var classTransfer: some View {
        if model.isUnified {
            Section {
                Label(L("Unified account: spot and perps already share one balance, so no transfer is needed."), systemImage: "info.circle")
                    .font(.caption)
            }
        }
        Section {
            Picker(L("From"), selection: $fromAcc) {
                ForEach(accountsList, id: \.self) { Text(accountTitle($0)).tag($0) }
            }
            Picker(L("To"), selection: $toAcc) {
                ForEach(accountsList, id: \.self) { Text(accountTitle($0)).tag($0) }
            }
            NumField(title: transferToken?.name ?? "USDC", text: $amountText) {
                Button("MAX") { amountText = Fmt.inputMax(maxClass, 2) }.font(.caption.bold())
            }
            LabeledContent(L("Available"), value: Fmt.num(maxClass, 2))
        } footer: {
            Text(L("HIP-3 dexes (stocks, indices) have separate margin. Move collateral to the dex before trading its markets, unless unified margin is enabled on app.hyperliquid.xyz."))
        }
        Section {
            submitButton(L("Transfer funds")) {
                guard let a = Fmt.parse(amountText), a > 0 else { throw HLError(L("Enter an amount")) }
                guard fromAcc != toAcc else { throw HLError(L("Choose different accounts")) }
                let pair = Set([fromAcc, toAcc])
                if pair == Set(["", "spot"]) {
                    try await model.usdClassTransfer(amount: a, toPerp: toAcc == "")
                } else {
                    guard let t = transferToken else { throw HLError(L("Token not found")) }
                    try await model.sendAsset(from: fromAcc, to: toAcc, token: t, amount: a)
                }
                return L("Transferred {0}", Fmt.num(a, 2) + " " + (transferToken?.name ?? "USDC"))
            }
        }
    }

    /// "" = main perps, "spot", or a HIP-3 dex name.
    private var accountsList: [String] { ["", "spot"] + model.perpDexs.map(\.name) }

    private func accountTitle(_ a: String) -> String {
        switch a {
        case "": return L("Perps")
        case "spot": return L("Spot")
        default: return "HIP-3 · \(a)"
        }
    }

    /// Collateral token of the HIP-3 dex involved in the transfer (USDC otherwise).
    private var transferToken: SpotToken? {
        let dex = [fromAcc, toAcc].first { $0 != "" && $0 != "spot" }
        return model.collateral(of: dex ?? "")
    }

    private var maxClass: Double {
        switch fromAcc {
        case "": return model.summary.withdrawable
        case "spot": return model.spotBalances.first { $0.coin == (transferToken?.name ?? "USDC") }?.available ?? 0
        default: return model.dexSummaries[fromAcc]?.withdrawable ?? 0
        }
    }

    @ViewBuilder private var withdraw: some View {
        let fee = cctpRoute ? HLBridge.cctpFee : HLBridge.legacyWithdrawFee
        let amount = Fmt.parse(amountText) ?? 0
        let gasUsd = cctpRoute ? (gasHype ?? 0) * model.spotPrice("HYPE") : 0
        // The web deducts HyperEVM gas from the amount when the HYPE balance cannot cover it.
        let gasFromAmount = cctpRoute && (gasHype ?? 0) > model.spotAvailable("HYPE") ? gasUsd : 0
        Section {
            TextField(L("Recipient address (0x…)"), text: $destination)
                .font(.system(.body, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button(L("My address")) { destination = model.account?.address ?? "" }.font(.caption)
            NumField(title: "USDC", text: $amountText) {
                Button("MAX") { amountText = Fmt.inputMax(model.withdrawableUSDC, 2) }.font(.caption.bold())
            }
            LabeledContent(L("Available"), value: Fmt.usd(model.withdrawableUSDC))
        } footer: {
            if model.isUnified {
                Text(L("Unified account: withdrawn from your USDC balance (shared by spot and perps)."))
            }
        }
        Section {
            Picker(L("Route"), selection: $cctpRoute) {
                Text(L("Arbitrum (CCTP)")).tag(true)
                Text(L("Arbitrum (legacy bridge)")).tag(false)
            }
            LabeledContent(L("Fee"), value: Fmt.num(fee, 2) + " USDC")
            if cctpRoute {
                LabeledContent(L("HyperEVM gas")) {
                    if let g = gasHype { Text("≈ \(Fmt.num(g, 6)) HYPE (\(Fmt.usd(gasUsd, 4)))") } else { Text("—") }
                }
            }
            if amount > 0 {
                LabeledContent(L("You receive ≈"), value: Fmt.num(max(0, amount - fee - gasFromAmount), 2) + " USDC")
            }
        } footer: {
            Text(cctpRoute
                 ? L("Recommended by Hyperliquid. Goes through the HyperEVM via Circle CCTP; usually a few minutes.")
                 : L("Legacy Arbitrum bridge. If the bridge is short of liquidity, the app switches to CCTP automatically."))
        }
        .task {
            if !routeApplied { cctpRoute = model.usdcWithdrawRoute != "bridge"; routeApplied = true }
            gasHype = await model.cctpGasHype()
        }
        Section {
            submitButton(L("Withdraw")) {
                guard Address.isValid(destination) else { throw HLError(L("Invalid address")) }
                guard let a = Fmt.parse(amountText), a > 0 else { throw HLError(L("Enter an amount")) }
                guard a > 2 * fee else { throw HLError(L("Minimum withdrawal is {0} USDC", Fmt.num(2 * fee, 2))) }
                guard a <= model.withdrawableUSDC + 0.000001 else { throw HLError(L("Not enough funds")) }
                guard a <= HLBridge.maxWithdrawal else { throw HLError(L("Maximum withdrawal is {0} USDC", Fmt.num(HLBridge.maxWithdrawal, 0))) }
                let viaCctp = try await model.withdraw(amount: a, destination: destination, cctp: cctpRoute)
                return L("Withdrawal of {0} sent", Fmt.usd(a)) + (viaCctp ? " (CCTP)" : "")
            }
        }
    }

    @ViewBuilder private var send: some View {
        Section {
            Picker(L("Asset"), selection: $tokenIndex) {
                if !model.isUnified { Text(L("USDC (perp balance)")).tag(-1) }
                ForEach(model.spotBalances) { b in Text(model.isUnified ? b.coin : L("{0} (spot)", b.coin)).tag(b.token) }
            }
            .onAppear {
                // Unified accounts keep USDC in the spot balance: send it as a spot token.
                if model.isUnified && tokenIndex == -1 {
                    tokenIndex = model.spotBalances.first { $0.coin == "USDC" }?.token ?? model.spotBalances.first?.token ?? 0
                }
            }
            TextField(L("Recipient address (0x…)"), text: $destination)
                .font(.system(.body, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
            NumField(title: L("Amount"), text: $amountText) {
                Button("MAX") { amountText = Fmt.inputMax(maxSend, 6) }.font(.caption.bold())
            }
            LabeledContent(L("Available"), value: Fmt.num(maxSend, 4))
        } footer: {
            Text(L("Instant transfer inside Hyperliquid with no fee. Double-check the address: transfers are irreversible."))
        }
        Section {
            submitButton(L("Send")) {
                guard Address.isValid(destination) else { throw HLError(L("Invalid address")) }
                guard let a = Fmt.parse(amountText), a > 0 else { throw HLError(L("Enter an amount")) }
                if tokenIndex == -1 {
                    try await model.sendUsd(amount: a, destination: destination)
                } else {
                    guard let t = model.spotTokens[tokenIndex] else { throw HLError(L("Token not found")) }
                    try await model.sendSpot(token: t, amount: a, destination: destination)
                }
                return L("Sent")
            }
        }
    }

    private var maxSend: Double {
        tokenIndex == -1 ? model.summary.withdrawable : max(0, model.spotBalances.first { $0.token == tokenIndex }?.available ?? 0)
    }

    @ViewBuilder private var deposit: some View {
        Section {
            NavigationLink { UnitDepositView() } label: {
                Label(L("BTC, ETH, SOL and other chains (Unit)"), systemImage: "bitcoinsign.circle")
            }
        } header: {
            Text(L("Other ways to deposit"))
        } footer: {
            Text(L("USDC from Arbitrum is below."))
        }
        if model.account?.kind == .wallet && model.network.isMainnet {
            Section {
                LabeledContent(L("From"), value: "\(model.account?.walletApp.flatMap(WalletApp.init(rawValue:))?.title ?? L("Wallet")) · Arbitrum")
                NumField(title: "USDC", text: $amountText) {
                    if let b = arbBalance {
                        Button("MAX") { amountText = Fmt.inputMax(b, 2) }.font(.caption.bold())
                    }
                }
                LabeledContent(L("USDC on Arbitrum")) {
                    if let b = arbBalance { Text(Fmt.num(b, 2)) } else { ProgressView().controlSize(.small) }
                }
                if let a = Fmt.parse(amountText), a > 0, a < HLBridge.minDeposit {
                    Text(L("Minimum deposit is 5 USDC")).font(.caption).foregroundStyle(Color.hlRed)
                }
                if let hash = depositHash {
                    Link(destination: URL(string: "https://arbiscan.io/tx/\(hash)")!) {
                        Label(L("Transaction sent: {0}", Address.short(hash)), systemImage: "checkmark.seal")
                    }
                }
                Picker(L("Route"), selection: $cctpRoute) {
                    Text(L("Arbitrum (CCTP)")).tag(true)
                    Text(L("Arbitrum (legacy bridge)")).tag(false)
                }
                .disabled(busy)
                if cctpRoute {
                    LabeledContent(L("Fee"), value: Fmt.num(HLBridge.cctpFee, 2) + " USDC")
                    if let a = Fmt.parse(amountText), a >= HLBridge.minDeposit {
                        LabeledContent(L("You receive ≈"), value: Fmt.num(a - HLBridge.cctpFee, 2) + " USDC")
                    }
                }
            } footer: {
                Text(cctpRoute
                     ? L("Recommended by Hyperliquid (Circle CCTP). The wallet asks twice: a USDC permission, then the transaction. Funds usually arrive within a minute. You need a little ETH on Arbitrum for gas.")
                     : L("Sends USDC on Arbitrum from your wallet to the Hyperliquid bridge; confirm it in the wallet. Funds arrive in about a minute. You need a little ETH on Arbitrum for gas. Deposits below 5 USDC are lost."))
            }
            .task {
                if !routeApplied { cctpRoute = model.usdcDepositRoute != "bridge"; routeApplied = true }
                arbBalance = await model.arbitrumUSDCBalance()
            }
            Section {
                PrimaryButton(title: L("Deposit"), busy: busy,
                              disabled: (Fmt.parse(amountText) ?? 0) < HLBridge.minDeposit) {
                    hideKeyboard()
                    guard let a = Fmt.parse(amountText) else { return }
                    busy = true
                    lastError = nil
                    walletUnanswered = false
                    depositHash = nil
                    Task {
                        do {
                            depositHash = try await model.deposit(amount: a, cctp: cctpRoute) { depositStep = $0 }
                            model.show(.success, L("Deposit sent. It will be credited in about a minute."))
                            Haptics.success(enabled: model.haptics)
                            amountText = ""
                            busy = false
                            depositStep = nil
                            arbBalance = await model.arbitrumUSDCBalance()
                        } catch {
                            lastError = error.localizedDescription
                            walletUnanswered = error is WalletTimeout
                            model.show(.error, error.localizedDescription)
                            Haptics.error(enabled: model.haptics)
                            busy = false
                            depositStep = nil
                        }
                    }
                }
                .listRowBackground(Color.clear)
            } footer: {
                if let s = depositStep {
                    Text(s).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                } else if let e = lastError {
                    Text(e).font(.footnote).foregroundStyle(Color.hlRed)
                }
            }
        } else {
            Section {
                Text(L("To deposit from the app, connect a wallet in Settings (Connect wallet). Otherwise deposit on app.hyperliquid.xyz. Note: sending USDC to your own address on Arbitrum does not deposit it to Hyperliquid."))
                    .font(.subheadline)
                if let a = model.account {
                    LabeledContent(L("Your address")) {
                        Text(Address.short(a.address)).font(.system(.body, design: .monospaced))
                    }
                    Button {
                        UIPasteboard.general.string = Address.checksum(a.address)
                        model.show(.success, L("Address copied"))
                    } label: { Label(L("Copy address"), systemImage: "doc.on.doc") }
                }
                Link(destination: URL(string: "https://app.hyperliquid.xyz/trade")!) {
                    Label(L("Open app.hyperliquid.xyz"), systemImage: "safari")
                }
            } footer: {
                Text(L("Minimum bridge deposit is 5 USDC. Deposits below the minimum are lost."))
            }
        }
    }

    @ViewBuilder
    private func submitButton(_ title: String, _ op: @escaping () async throws -> String) -> some View {
        if let e = lastError {
            Label(e, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(Color.hlRed)
                .listRowBackground(Color.clear)
        }
        PrimaryButton(title: title, busy: busy,
                      disabled: !(model.account?.kind.canTransfer ?? false)
                        || (model.activeSubAccount != nil && (kind == .withdraw || kind == .send))) {
            hideKeyboard()
            busy = true
            lastError = nil
            walletUnanswered = false
            Task {
                do {
                    let msg = try await op()
                    model.show(.success, msg)
                    Haptics.success(enabled: model.haptics)
                    dismiss()
                } catch {
                    lastError = error.localizedDescription
                    walletUnanswered = error is WalletTimeout
                    model.show(.error, error.localizedDescription)
                    Haptics.error(enabled: model.haptics)
                }
                busy = false
            }
        }
        .listRowBackground(Color.clear)
    }
}
