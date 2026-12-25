import UIKit
import HyperCore

/// The wallet got a request (or a connection link) and never answered. Often the wallet dropped the session on its
/// side while this app still keeps it: only a new connection helps.
struct WalletTimeout: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// Keeps the WalletConnect session of the active account alive and restores it where it is needed, so nobody has
/// to go to Settings in the middle of a deposit.
extension AppModel {
    var connectedWalletApp: WalletApp { account?.walletApp.flatMap(WalletApp.init(rawValue:)) ?? .other }

    /// Whether the wallet can be asked right now. `chainId`: also send transactions on this network.
    func walletReady(chainId: UInt64? = nil) -> Bool {
        guard let acc = account, acc.kind == .wallet else { return true }
        guard let topic = acc.wcTopic else { return false }
        return WalletConnectService.shared.isReady(topic: topic, chainId: chainId)
    }

    /// The active wallet account with a live session. When the session is gone (they last 7 days) the wallet is asked
    /// to connect again and the caller goes on. `onStep` gets what the user has to do; otherwise a toast tells it.
    func ensureWallet(chainId: UInt64? = nil, force: Bool = false,
                      onStep: ((String) -> Void)? = nil) async throws -> (account: Account, topic: String) {
        guard let acc = account, acc.kind == .wallet else { throw HLError(L("Connect a wallet in Settings first")) }
        let wc = WalletConnectService.shared
        if !force, let topic = acc.wcTopic, wc.isReady(topic: topic, chainId: chainId) { return (acc, topic) }
        guard walletPairing == nil else { throw HLError(L("Already waiting for the wallet to connect")) }

        let app = acc.walletApp.flatMap(WalletApp.init(rawValue:)) ?? .other
        let text = L("Approve the connection in {0}, then come back here", app.title)
        if let onStep { onStep(text) } else { show(.info, text) }
        let link = try await wc.startPairing()
        walletPairing = link
        defer { walletPairing = nil }
        app.open(uri: link)
        let new = try await wc.waitForSession(address: acc.address, chainId: acc.wcChainId, seconds: 180)
        guard new.address == acc.address.lowercased() else {
            wc.disconnect(topic: new.topic)
            throw HLError(L("The wallet returned a different address ({0}). Switch the account in the wallet.", Address.short(new.address)))
        }
        guard let i = accounts.firstIndex(where: { $0.id == acc.id }) else {
            wc.disconnect(topic: new.topic)
            throw HLError(L("Cancelled"))
        }
        if let old = acc.wcTopic, old != new.topic, wc.hasSession(topic: old) { wc.disconnect(topic: old) }
        accounts[i].wcTopic = new.topic
        accounts[i].wcChainId = new.chainId
        // The next request opens the wallet again, which iOS allows only from the foreground.
        while UIApplication.shared.applicationState != .active { try await Task.sleep(for: .milliseconds(300)) }
        return (accounts.first { $0.id == acc.id } ?? acc, new.topic)
    }

    /// "Reconnect" button: a new session even if the old one looks alive.
    func reconnectWallet() async {
        do {
            _ = try await ensureWallet(force: true)
            show(.success, L("Wallet connected"))
            Haptics.success(enabled: haptics)
        } catch {
            show(.error, error.localizedDescription)
            Haptics.error(enabled: haptics)
        }
    }

    /// A session ends after 7 days unless it is extended: once a day, for every connected wallet.
    func extendWalletSessions() {
        let topics = accounts.filter { $0.kind == .wallet }.compactMap(\.wcTopic)
        guard !topics.isEmpty else { return }
        let key = "wcExtendedAt", now = Date().timeIntervalSince1970
        let done = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]).filter { topics.contains($0.key) }
        let due = topics.filter { now - (done[$0] ?? 0) > 86_400 }
        guard !due.isEmpty else { return }
        Task {
            var done = done
            for t in due {
                if await WalletConnectService.shared.extend(topic: t) { done[t] = now }
            }
            UserDefaults.standard.set(done, forKey: key)
        }
    }
}
