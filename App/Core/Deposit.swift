import Foundation
import HyperCore

/// Error answered by an Ethereum node (as opposed to not reaching it).
private struct RPCError: Error {
    let message: String
    let isRevert: Bool
}

/// USDC deposits from Arbitrum, signed in the connected wallet.
extension AppModel {
    /// JSON-RPC call to a public Arbitrum node. Throws RPCError when the node answered with an error.
    private func arbitrumRPC(_ method: String, _ params: [MP]) async throws -> JSON {
        let body = MP.map([("jsonrpc", .str("2.0")), ("id", .int(1)), ("method", .str(method)), ("params", .arr(params))])
        var req = URLRequest(url: URL(string: "https://arb1.arbitrum.io/rpc")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.json().utf8)
        req.timeoutInterval = 10
        let (data, _) = try await URLSession.shared.data(for: req)
        let j = try JSON.parse(data)
        if let msg = j["error"]["message"].string {
            throw RPCError(message: msg, isRevert: j["error"]["code"].int == 3 || msg.contains("revert"))
        }
        return j["result"]
    }

    private func arbitrumCall(to: String, data: String, from: String? = nil) async throws -> String {
        var tx: [(String, MP)] = [("to", .str(to)), ("data", .str(data))]
        if let from { tx.append(("from", .str(from))) }
        return try await arbitrumRPC("eth_call", [.map(tx), .str("latest")]).str
    }

    /// USDC balance of the account on Arbitrum One.
    func arbitrumUSDCBalance() async -> Double? {
        guard let addr = account?.address,
              let hex = try? await arbitrumCall(to: HLBridge.arbitrumUSDC, data: ERC20.balanceOfData(owner: addr)),
              hex.count > 2 else { return nil }
        return ERC20.units(hex: hex, decimals: HLBridge.usdcDecimals)
    }

    /// true = succeeded, false = failed on chain, nil = not known yet after `seconds`.
    private func waitForArbitrum(_ hash: String, seconds: Int) async -> Bool? {
        for _ in 0..<max(1, seconds / 2) {
            if let r = try? await arbitrumRPC("eth_getTransactionReceipt", [.str(hash)]), let status = r["status"].string {
                return status == "0x1"
            }
            try? await Task.sleep(for: .seconds(2))
        }
        return nil
    }

    /// Runs a transaction on a node without sending it, and stops when the contract would refuse it.
    /// An unreachable node is not a reason to stop: the wallet runs the same check.
    private func simulate(from: String, to: String, data: String) async throws {
        do {
            _ = try await arbitrumCall(to: to, data: data, from: from)
        } catch let e as RPCError where e.isRevert {
            throw HLError(L("Arbitrum would reject this deposit ({0}). Nothing was sent.", e.message))
        } catch {}
    }

    /// Deposits USDC from Arbitrum and returns the transaction hash. `onStep` gets what the user has to do now.
    func deposit(amount: Double, cctp: Bool, onStep: @escaping (String) -> Void) async throws -> String {
        guard network.isMainnet else { throw HLError(L("Deposits from the app are available on Mainnet only")) }
        guard var acc = account, acc.kind == .wallet else {
            throw HLError(L("Connect a wallet in Settings to deposit"))
        }
        guard amount >= HLBridge.minDeposit else { throw HLError(L("Minimum deposit is 5 USDC")) }
        guard !cctp || amount <= HLBridge.maxCctpDeposit else {
            throw HLError(L("Maximum deposit is {0} USDC", Fmt.num(HLBridge.maxCctpDeposit, 0)))
        }
        if let b = await arbitrumUSDCBalance(), amount > b + 0.000001 {
            throw HLError(L("Not enough USDC on Arbitrum: {0}", Fmt.num(b, 2)))
        }
        let code = (try? await arbitrumRPC("eth_getCode", [.str(acc.address), .str("latest")]).str) ?? "0x"
        let isSmartAccount = code.count > 2
        // A smart account may have its gas paid by the wallet.
        if !isSmartAccount, let eth = try? await arbitrumRPC("eth_getBalance", [.str(acc.address), .str("latest")]).string,
           ERC20.units(hex: eth, decimals: 18) == 0 {
            throw HLError(L("There is no ETH on Arbitrum to pay for gas. A few cents are enough."))
        }

        // Before any signature: a lost session, or one without this network, would fail only later.
        let ready = try await ensureWallet(chainId: HLBridge.arbitrumChainId, onStep: onStep)
        acc = ready.account
        let topic = ready.topic
        try WalletConnectService.shared.checkTransactions(topic: topic, chainId: HLBridge.arbitrumChainId)

        let units = ERC20.baseUnits(amount, decimals: HLBridge.usdcDecimals)
        let hash: String
        if !cctp {
            onStep(L("Confirm the transaction in the wallet"))
            hash = try await sendArbitrum(acc, topic, to: HLBridge.arbitrumUSDC,
                                          data: ERC20.transferData(to: HLBridge.mainnetBridge, amount: units))
        } else if isSmartAccount {
            hash = try await depositFromSmartAccount(acc, topic, units: units, onStep: onStep)
        } else {
            hash = try await depositWithAuthorization(acc, topic, units: units, onStep: onStep)
        }
        Task { await followDeposit(hash, cctp: cctp) }
        return hash
    }

    private func sendArbitrum(_ acc: Account, _ topic: String, to: String, data: String) async throws -> String {
        try await WalletConnectService.shared.sendTransaction(
            topic: topic, from: acc.address, chainId: HLBridge.arbitrumChainId, to: to, data: data,
            wallet: acc.walletApp.flatMap(WalletApp.init(rawValue:)))
    }

    /// Signature (moves nothing by itself), then one transaction.
    private func depositWithAuthorization(_ acc: Account, _ topic: String, units: UInt64, onStep: (String) -> Void) async throws -> String {
        let auth = CCTPDeposit.Authorization(from: acc.address, value: units,
                                             validBefore: UInt64(Date().timeIntervalSince1970) + 3600)
        onStep(L("Step 1 of 2: sign the USDC permission in the wallet"))
        let sig = try await WalletConnectService.shared.signTypedData(
            topic: topic, address: acc.address, chainId: HLBridge.arbitrumChainId, json: auth.typedDataJSON(),
            wallet: acc.walletApp.flatMap(WalletApp.init(rawValue:)))
        guard sig.recoverAddress(digest: auth.digest)?.lowercased() == acc.address.lowercased() else {
            throw HLError(L("The wallet signed with a different account. Select {0} in the wallet and try again.", Address.short(acc.address)))
        }
        let data = CCTPDeposit.calldata(auth, signature: sig)
        try await simulate(from: acc.address, to: CCTPDeposit.extensionContract, data: data)
        onStep(L("Step 2 of 2: confirm the transaction in the wallet"))
        return try await sendArbitrum(acc, topic, to: CCTPDeposit.extensionContract, data: data)
    }

    /// Approval of exactly this amount (skipped when an earlier attempt left one), then the deposit.
    private func depositFromSmartAccount(_ acc: Account, _ topic: String, units: UInt64, onStep: (String) -> Void) async throws -> String {
        let allowance = try? await arbitrumCall(to: HLBridge.arbitrumUSDC,
                                                data: ERC20.allowanceData(owner: acc.address, spender: CCTPDeposit.tokenMessenger))
        if ERC20.units(hex: allowance ?? "0x", decimals: 0) < Double(units) {
            onStep(L("Step 1 of 2: approve the USDC amount in the wallet"))
            let approval = try await sendArbitrum(acc, topic, to: HLBridge.arbitrumUSDC,
                                                  data: ERC20.approveData(spender: CCTPDeposit.tokenMessenger, amount: units))
            onStep(L("Waiting for the approval to be confirmed on Arbitrum"))
            switch await waitForArbitrum(approval, seconds: 60) {
            case .some(true): break
            case .some(false): throw HLError(L("The approval failed on Arbitrum. No USDC was moved."))
            case .none: throw HLError(L("The approval is not confirmed yet. Try the deposit again in a minute; no USDC was moved."))
            }
        }
        let data = CCTPDeposit.burnCalldata(value: units, recipient: acc.address)
        try await simulate(from: acc.address, to: CCTPDeposit.tokenMessenger, data: data)
        onStep(L("Step 2 of 2: confirm the transaction in the wallet"))
        return try await sendArbitrum(acc, topic, to: CCTPDeposit.tokenMessenger, data: data)
    }

    /// Reports a failed transaction and refreshes the balance while the deposit is being credited.
    private func followDeposit(_ hash: String, cctp: Bool) async {
        if await waitForArbitrum(hash, seconds: 120) == false {
            show(.error, L("The deposit transaction failed on Arbitrum. The USDC stayed in your wallet."))
            return
        }
        // CCTP is credited within about 10 seconds, the bridge within about a minute.
        for _ in 0..<6 {
            try? await Task.sleep(for: .seconds(cctp ? 5 : 15))
            await refreshAccount()
        }
        await refreshHistory()
    }
}
