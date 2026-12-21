import Foundation

/// USDC deposit from Arbitrum through Circle's CCTP, exactly as app.hyperliquid.xyz does it.
/// Normal wallet: the user signs a USDC authorization (EIP-3009), then one transaction hands it to Circle's
/// CctpExtension. Smart account (EIP-7702), which cannot sign the authorization: an approval, then a direct burn.
/// Either way the USDC is burned and Circle's forwarder on the HyperEVM credits the user's perps balance.
/// The calldata is tested against references accepted by the live contracts (tools/gen_cctp_vector.py).
public enum CCTPDeposit {
    /// Circle's CctpExtension on Arbitrum One: receives the authorized USDC and burns it.
    public static let extensionContract = "0xa95d9c1f655341597c94393fddc30cf3c08e4fce"
    /// Circle's CctpForwarder on the HyperEVM: mint recipient and only allowed caller.
    public static let forwarder = "0xb21d281dedb17ae5b501f6aa8256fe38c4e45757"
    /// Circle's TokenMessengerV2 on Arbitrum One, for the direct burn.
    public static let tokenMessenger = "0x28b5a0e9c621a5badaa536219b3a228c8168cf5d"
    public static let hyperEvmDomain: UInt64 = 19
    /// Maximum fee taken from the amount, in USDC base units (0.2 USDC, as the web app).
    public static let maxFee: UInt64 = 200_000
    public static let minFinality: UInt64 = 1000
    public static let selector: [UInt8] = Array(Keccak.hash256(
        "batchDepositForBurnWithAuth((uint256,uint256,uint256,bytes32,uint8,bytes32,bytes32),"
            + "(uint256,uint32,bytes32,bytes32,uint256,uint32,bytes))").prefix(4))
    public static let burnSelector: [UInt8] = Array(Keccak.hash256(
        "depositForBurnWithHook(uint256,uint32,bytes32,address,bytes32,uint256,uint32,bytes)").prefix(4))

    static let fields = [EIP712.Field("from", "address"), EIP712.Field("to", "address"), EIP712.Field("value", "uint256"),
                         EIP712.Field("validAfter", "uint256"), EIP712.Field("validBefore", "uint256"), EIP712.Field("nonce", "bytes32")]

    /// USDC authorization for one deposit. Only the extension contract can use it, once, before `validBefore`.
    public struct Authorization {
        public let from: String
        public let value: UInt64
        public let validAfter: UInt64
        public let validBefore: UInt64
        public let nonce: [UInt8]

        public init(from: String, value: UInt64, validAfter: UInt64 = 0, validBefore: UInt64,
                    nonce: [UInt8] = (0..<32).map { _ in UInt8.random(in: 0...255) }) {
            precondition(nonce.count == 32)
            self.from = from.lowercased(); self.value = value
            self.validAfter = validAfter; self.validBefore = validBefore; self.nonce = nonce
        }

        /// EIP-712 digest, to check that the wallet signed with the expected account.
        public var digest: [UInt8] {
            EIP712.digest(
                domainSeparator: EIP712.domainSeparator(name: "USD Coin", version: "2", chainId: HLBridge.arbitrumChainId,
                                                        verifyingContract: HLBridge.arbitrumUSDC),
                structHash: EIP712.structHash("ReceiveWithAuthorization", CCTPDeposit.fields, [
                    "from": .address(from), "to": .address(CCTPDeposit.extensionContract), "value": .uint(value),
                    "validAfter": .uint(validAfter), "validBefore": .uint(validBefore), "nonce": .bytes32(nonce)]))
        }

        /// Typed data for `eth_signTypedData_v4`.
        public func typedDataJSON() -> String {
            func types(_ fs: [EIP712.Field]) -> MP { .arr(fs.map { .map([("name", .str($0.name)), ("type", .str($0.type))]) }) }
            let domain = [EIP712.Field("name", "string"), EIP712.Field("version", "string"),
                          EIP712.Field("chainId", "uint256"), EIP712.Field("verifyingContract", "address")]
            return MP.map([
                ("types", .map([("EIP712Domain", types(domain)), ("ReceiveWithAuthorization", types(CCTPDeposit.fields))])),
                ("primaryType", .str("ReceiveWithAuthorization")),
                ("domain", .map([("name", .str("USD Coin")), ("version", .str("2")), ("chainId", .int(Int64(HLBridge.arbitrumChainId))),
                                 ("verifyingContract", .str(HLBridge.arbitrumUSDC))])),
                ("message", .map([("from", .str(from)), ("to", .str(CCTPDeposit.extensionContract)), ("value", .str(String(value))),
                                  ("validAfter", .str(String(validAfter))), ("validBefore", .str(String(validBefore))),
                                  ("nonce", .str(Hex.encode(nonce)))])),
            ]).json()
        }
    }

    /// Forwarding instruction for the HyperEVM side: "cctp-forward" padded to 24 bytes, version 0, length 24,
    /// the recipient's address and the destination dex (0 = perps).
    public static func hookData(recipient: String) -> [UInt8] {
        let tag = Array("cctp-forward".utf8)
        let address = Hex.decode(recipient) ?? []
        precondition(address.count == 20)
        var out: [UInt8] = tag
        out.append(contentsOf: [UInt8](repeating: 0, count: 24 - tag.count))
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 24])
        out.append(contentsOf: address)
        out.append(contentsOf: [0, 0, 0, 0])
        return out
    }

    /// ABI encoding of the `bytes` argument: length, data, padding to a full word.
    private static func tail(_ hook: [UInt8]) -> [UInt8] {
        ERC20.word(UInt64(hook.count)) + hook + [UInt8](repeating: 0, count: (32 - hook.count % 32) % 32)
    }

    /// Calldata of batchDepositForBurnWithAuth: the signed authorization and the burn that credits its signer.
    public static func calldata(_ a: Authorization, signature: HLSignature) -> String {
        // First tuple (static): the authorization and its signature. Then the offset of the second one.
        let words: [[UInt8]] = [
            ERC20.word(a.value), ERC20.word(a.validAfter), ERC20.word(a.validBefore), a.nonce,
            ERC20.word(UInt64(signature.v)), signature.r, signature.s,
            ERC20.word(8 * 32),
            ERC20.word(a.value), ERC20.word(hyperEvmDomain), ERC20.word(address: forwarder), ERC20.word(address: forwarder),
            ERC20.word(maxFee), ERC20.word(minFinality), ERC20.word(7 * 32),
        ]
        return Hex.encode(selector + words.flatMap { $0 } + tail(hookData(recipient: a.from)))
    }

    /// Calldata of depositForBurnWithHook, sent by the account itself after approving the token messenger.
    public static func burnCalldata(value: UInt64, recipient: String) -> String {
        let words: [[UInt8]] = [
            ERC20.word(value), ERC20.word(hyperEvmDomain), ERC20.word(address: forwarder),
            ERC20.word(address: HLBridge.arbitrumUSDC), ERC20.word(address: forwarder),
            ERC20.word(maxFee), ERC20.word(minFinality), ERC20.word(8 * 32),
        ]
        return Hex.encode(burnSelector + words.flatMap { $0 } + tail(hookData(recipient: recipient)))
    }
}
