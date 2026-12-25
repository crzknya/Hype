import SwiftUI
import CoreImage.CIFilterBuiltins
import HyperCore

/// Connects an external wallet over WalletConnect and approves an on-device trading key
/// (the same "Enable trading" flow as app.hyperliquid.xyz). `renew` re-approves the key for an existing account.
struct ConnectWalletView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let renew: Account?

    enum Step: Equatable {
        case idle, pairing, waitingSession, approving, done
        /// The address has no Hyperliquid account yet: the exchange accepts "Enable trading" only after a deposit.
        case needsDeposit
        case failed(String)
    }

    @State private var walletApp: WalletApp = .rabby
    @State private var name = ""
    @State private var step: Step = .idle
    @State private var uri: PairingLink?
    @State private var address: String?
    @State private var showQR = false
    @State private var flow: Task<Void, Never>?
    @State private var showDeposit = false
    /// The wallet saved without a trading key because the address had no deposit yet.
    @State private var savedAccount: Account?

    var body: some View {
        NavigationStack {
            Form {
                if renew == nil {
                    Section {
                        Picker(L("Wallet"), selection: $walletApp) {
                            ForEach(WalletApp.allCases) { Text($0.title).tag($0) }
                        }
                        TextField(L("Name (e.g. Main)"), text: $name)
                    } footer: {
                        Text(L("Your wallet signs once to allow a trading key stored on this phone. Orders are then placed without prompts; withdrawals and transfers are confirmed in the wallet. The trading key cannot withdraw funds."))
                    }
                }

                Section(L("Progress")) {
                    stepRow(L("Connect the wallet"), active: step == .pairing || step == .waitingSession,
                            done: address != nil)
                    if let address { LabeledContent(L("Address"), value: Address.short(address)).font(.caption) }
                    stepRow(L("Sign “Enable trading” in the wallet"), active: step == .approving, done: step == .done)
                    if case .failed(let msg) = step {
                        Text(msg).font(.caption).foregroundStyle(Color.hlRed)
                    }
                }

                if step == .needsDeposit {
                    Section {
                        Label(L("This address has no Hyperliquid account yet. The account is created by the first deposit (at least 5 USDC from Arbitrum); until then the exchange does not allow enabling trading."),
                              systemImage: "info.circle")
                            .font(.caption)
                        Text(L("The wallet is saved in the app. Deposit now; once the USDC arrives (about a minute), tap “Enable trading” below or in Settings."))
                            .font(.caption).foregroundStyle(Color.hlMuted)
                    }
                }

                if let uri, step == .waitingSession {
                    Section {
                        Button { walletApp.open(uri: uri) } label: {
                            Label(L("Open {0} again", walletApp.title), systemImage: "arrow.up.forward.app")
                        }
                        Button {
                            UIPasteboard.general.string = uri.absolute
                            model.show(.success, L("Link copied"))
                        } label: { Label(L("Copy connection link"), systemImage: "doc.on.doc") }
                        Button { showQR.toggle() } label: { Label(L("Show QR code"), systemImage: "qrcode") }
                        if showQR, let img = qrImage(uri.absolute) {
                            Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                                .frame(maxWidth: 240).frame(maxWidth: .infinity)
                                .padding(8).background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                        }
                    } footer: {
                        Text(L("If the wallet did not open, copy the link and paste it in the wallet's WalletConnect screen, or scan the QR code."))
                    }
                }

                Section {
                    switch step {
                    case .idle, .failed:
                        PrimaryButton(title: renew == nil ? L("Connect {0}", walletApp.title) : renewTitle) { start() }
                    case .needsDeposit:
                        PrimaryButton(title: L("Deposit USDC")) { showDeposit = true }
                        Button(L("Enable trading")) { start() }
                            .frame(maxWidth: .infinity)
                        Button(L("Later")) { dismiss() }
                            .frame(maxWidth: .infinity).foregroundStyle(Color.hlMuted)
                    case .done:
                        PrimaryButton(title: L("Done")) { dismiss() }
                    default:
                        HStack { Spacer(); ProgressView(); Spacer() }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(renew == nil ? L("Connect wallet") : renewTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Close")) {
                        flow?.cancel()
                        WalletConnectService.shared.cancelPairing()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let r = renew, let w = r.walletApp.flatMap(WalletApp.init(rawValue:)) { walletApp = w }
            }
            .sheet(isPresented: $showDeposit) { TransferSheet(kind: .deposit) }
        }
    }

    /// A wallet saved before its first deposit has no trading key yet: "Enable trading" rather than "Renew".
    private var renewTitle: String {
        renew?.privateKey == nil ? L("Enable trading") : L("Renew trading key")
    }

    private func stepRow(_ title: String, active: Bool, done: Bool) -> some View {
        HStack {
            if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.hlGreen) }
            else if active { ProgressView().controlSize(.small) }
            else { Image(systemName: "circle").foregroundStyle(Color.hlMuted) }
            Text(title)
        }
    }

    private func start() {
        flow = Task { await run() }
    }

    private func run() async {
        let wc = WalletConnectService.shared
        // After "Deposit first" the wallet is already saved: retry the approval with it.
        // (as it is now: a deposit in between may have renewed the session).
        let renew = (self.renew ?? savedAccount).map { r in model.accounts.first { $0.id == r.id } ?? r }
        do {
            let topic: String
            let addr: String
            let chainId: UInt64
            if let r = renew, let t = r.wcTopic, wc.sessionSupportsAll(topic: t) {
                topic = t; addr = r.address; chainId = r.wcChainId ?? 42161
                address = addr
            } else {
                step = .pairing
                let pairing = try await wc.startPairing()
                uri = pairing
                step = .waitingSession
                walletApp.open(uri: pairing)
                let connected = try await wc.waitForSession()
                topic = connected.topic; addr = connected.address; chainId = connected.chainId
                address = addr
                if let r = renew, r.address.lowercased() != addr {
                    throw HLError(L("The wallet returned a different address ({0}). Switch the account in the wallet.", Address.short(addr)))
                }
            }

            step = .approving
            let (agent, agentKey) = try HLWallet.generate()
            let nonce = model.nextNonce()
            let action = HLAction.approveAgent(agentAddress: agent.address, agentName: "Hype iOS", nonce: nonce,
                                               mainnet: model.network.isMainnet, chainId: chainId)
            let sig = try await wc.signTypedData(topic: topic, address: addr, chainId: chainId,
                                                 json: action.typedDataJSON(), wallet: walletApp)
            // The wallet must have signed with the connected account (not another account selected in the wallet).
            guard sig.recoverAddress(digest: HLSigning.userSignedDigest(action))?.lowercased() == addr.lowercased() else {
                throw HLError(L("The wallet signed with a different account. Select {0} in the wallet and try again.", Address.short(addr)))
            }
            let res = try await model.api.exchange(action: action.action, nonce: nonce, signature: sig, vault: nil)
            guard res["status"].str == "ok" else {
                let msg = res["response"].string ?? L("Unknown error")
                if msg.contains("Must deposit before performing actions") {
                    // New address: keep the wallet (watch + deposit work, trading is enabled after the deposit).
                    if renew == nil {
                        var acc = Account(name: name.isEmpty ? walletApp.title : name, address: addr, kind: .wallet, signerAddress: nil)
                        acc.wcTopic = topic
                        acc.wcChainId = chainId
                        acc.walletApp = walletApp.rawValue
                        model.addAccount(acc, key: nil)
                        savedAccount = acc
                    }
                    step = .needsDeposit
                    return
                }
                throw HLError(model.translate(msg))
            }

            if let r = renew, let i = model.accounts.firstIndex(where: { $0.id == r.id }) {
                if let old = r.wcTopic, old != topic { wc.disconnect(topic: old) }
                Keychain.set(agentKey, for: r.keychainKey)
                model.accounts[i].signerAddress = agent.address
                model.accounts[i].wcTopic = topic
                model.accounts[i].wcChainId = chainId
            } else {
                var acc = Account(name: name.isEmpty ? walletApp.title : name, address: addr, kind: .wallet,
                                  signerAddress: agent.address)
                acc.wcTopic = topic
                acc.wcChainId = chainId
                acc.walletApp = walletApp.rawValue
                model.addAccount(acc, key: agentKey)
            }
            step = .done
            model.show(.success, L("Wallet connected, trading enabled"))
            Haptics.success(enabled: model.haptics)
        } catch is CancellationError {
            step = .idle
        } catch {
            step = .failed(error.localizedDescription)
            Haptics.error(enabled: model.haptics)
        }
    }

    private func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Wallet connection inside a form: a hint when the session is gone, ways to open the wallet again while it is
/// being connected, and a reconnect button when the wallet does not answer.
struct WalletSessionSection: View {
    @Environment(AppModel.self) private var model
    /// The session is gone: the next request connects the wallet first.
    var lost = false
    /// The wallet did not answer the last request.
    var unanswered = false

    var body: some View {
        if model.account?.kind == .wallet {
            let app = model.connectedWalletApp
            if let link = model.walletPairing {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Approve the connection in {0}, then come back here", app.title)).font(.subheadline)
                    }
                    Button { app.open(uri: link) } label: { Label(L("Open {0} again", app.title), systemImage: "arrow.up.forward.app") }
                    Button {
                        UIPasteboard.general.string = link.absolute
                        model.show(.success, L("Link copied"))
                    } label: { Label(L("Copy connection link"), systemImage: "doc.on.doc") }
                    Button(L("Cancel"), role: .cancel) { WalletConnectService.shared.cancelPairing() }
                }
            } else if lost || unanswered {
                Section {
                    Button { Task { await model.reconnectWallet() } } label: {
                        Label(L("Reconnect {0}", app.title), systemImage: "link.circle")
                    }
                } footer: {
                    Text(lost ? L("{0} is disconnected. When you continue, it will first ask to approve the connection.", app.title)
                              : L("If {0} shows no request, the connection may be lost on its side.", app.title))
                }
            }
        }
    }
}
