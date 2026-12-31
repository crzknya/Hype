import XCTest
@testable import HyperCore

/// Vectors produced by tools/gen_vectors.py using the official hyperliquid-python-sdk.
final class HyperCoreTests: XCTestCase {
    var v: JSON!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "vectors", withExtension: "json"))
        v = try JSON.parse(Data(contentsOf: url))
    }

    func testKeccak() {
        XCTAssertEqual(Hex.encode(Keccak.hash256([]), prefix: false), v["keccakEmpty"].str)
        XCTAssertEqual(Hex.encode(Keccak.hash256("abc"), prefix: false), v["keccakAbc"].str)
        // Multi-block input (> 136 bytes) sanity: must not crash and be 32 bytes.
        XCTAssertEqual(Keccak.hash256([UInt8](repeating: 7, count: 300)).count, 32)
    }

    func testAddress() throws {
        let w = try HLWallet(privateKeyHex: v["privateKey"].str)
        XCTAssertEqual(w.address, v["address"].str.lowercased())
        XCTAssertEqual(Address.checksum(w.address), v["address"].str)
    }

    /// Rebuild the Python test actions with our builders.
    func buildAction(_ name: String) -> MP {
        let mainOrder = OrderWire(asset: 4, isBuy: true, limitPx: HLNum.wire(1670.1), sz: HLNum.wire(0.0147), reduceOnly: false, kind: .limit(tif: .gtc))
        let tp = OrderWire(asset: 4, isBuy: false, limitPx: HLNum.wire(1800), sz: HLNum.wire(0.0147), reduceOnly: true,
                           kind: .trigger(triggerPx: HLNum.wire(1800), isMarket: true, tpsl: .tp))
        switch name {
        case "order", "orderVaultTestnet", "orderExpires": return HLAction.order([mainOrder, tp], grouping: .normalTpsl)
        case "cancel": return HLAction.cancel([(4, 123456789)])
        case "leverage": return HLAction.updateLeverage(asset: 0, isCross: true, leverage: 10)
        case "twap": return HLAction.twapOrder(asset: 1, isBuy: true, sz: "1.5", reduceOnly: false, minutes: 30, randomize: true)
        case "spotCloid":
            return HLAction.order([OrderWire(asset: 10107, isBuy: false, limitPx: "0.00012345", sz: "100000", reduceOnly: false,
                                             kind: .limit(tif: .ioc), cloid: "0x00000000000000000000000000000001")])
        case "setReferrer": return HLAction.setReferrer(code: "HYPEIOS")
        case "createSub": return HLAction.createSubAccount(name: "bot 1")
        case "subModify": return HLAction.subAccountModify(subAccountUser: "0x90da2f893dd7a5bc75c7e60a8d8ec0a7ec8ce285", name: "scalp")
        case "subTransfer": return HLAction.subAccountTransfer(subAccountUser: "0x90da2f893dd7a5bc75c7e60a8d8ec0a7ec8ce285", isDeposit: true, usdMicros: 12_500_000)
        case "subSpot":
            return HLAction.subAccountSpotTransfer(subAccountUser: "0x90da2f893dd7a5bc75c7e60a8d8ec0a7ec8ce285", isDeposit: false,
                                                   token: "USDC:0x6d1e7cde53ba9467b783cb7c530ce054", amount: "3.5")
        case "trailingPct":
            return HLAction.trailingStop(asset: 0, isBuy: false, sz: "0.01", reduceOnly: true, retracementPct: "1.5000%", retracementPx: nil, activationPx: nil)
        case "trailingPx":
            return HLAction.trailingStop(asset: 3, isBuy: true, sz: "2", reduceOnly: false, retracementPct: nil, retracementPx: "25", activationPx: "61000")
        case "modifyCloid":
            return HLAction.modify(cloid: "0x00000000000000000000000000000001",
                                   order: OrderWire(asset: 0, isBuy: true, limitPx: "60000", sz: "0.01", reduceOnly: false,
                                                    kind: .limit(tif: .alo), cloid: "0x00000000000000000000000000000001"))
        default: fatalError("unknown case \(name)")
        }
    }

    func testRecoverAddress() throws {
        let w = try HLWallet(privateKeyHex: v["privateKey"].str)
        let digest = Keccak.hash256("hype recover test")
        let sig = w.sign(digest: digest)
        XCTAssertEqual(sig.recoverAddress(digest: digest), w.address.lowercased())
        XCTAssertEqual(sig.recoverAddress(digest: digest)?.lowercased(), v["address"].str.lowercased())
        let other = Keccak.hash256("other message")
        XCTAssertNotEqual(sig.recoverAddress(digest: other), w.address.lowercased())
        XCTAssertNil(HLSignature(r: [UInt8](repeating: 0, count: 32), s: sig.s, v: sig.v).recoverAddress(digest: digest))
    }

    func testERC20BigAmounts() {
        // 1.5 HYPE with 18 decimals = 1_500_000_000_000_000_000 = 0x14d1120d7b160000
        let w = ERC20.baseUnitsWord(1.5, decimals: 18)
        XCTAssertEqual(w.count, 32)
        XCTAssertEqual(Hex.encode(w, prefix: false).suffix(16), "14d1120d7b160000")
        XCTAssertEqual(ERC20.quantity(w), "0x14d1120d7b160000")
        XCTAssertEqual(ERC20.quantity(ERC20.baseUnitsWord(0, decimals: 18)), "0x0")
        XCTAssertEqual(ERC20.units(hex: "0x14d1120d7b160000", decimals: 18), 1.5, accuracy: 1e-12)
        XCTAssertEqual(HLBridge.systemAddress(tokenIndex: 268), "0x200000000000000000000000000000000000010c")
        XCTAssertEqual(HLBridge.systemAddress(tokenIndex: 150), "0x2222222222222222222222222222222222222222")
    }

    func testL1Actions() throws {
        let w = try HLWallet(privateKeyHex: v["privateKey"].str)
        for c in v["l1"].array {
            let name = c["name"].str
            let action = buildAction(name)
            XCTAssertEqual(Hex.encode(action.pack(), prefix: false), c["msgpack"].str, "msgpack \(name)")
            let nonce = UInt64(c["nonce"].int64!)
            let expires = c["expiresAfter"].int64.map { UInt64($0) }
            let vault = c["vault"].string
            let hash = HLSigning.actionHash(action, vault: vault, nonce: nonce, expiresAfter: expires)
            XCTAssertEqual(Hex.encode(hash, prefix: false), c["actionHash"].str, "hash \(name)")
            let digest = HLSigning.l1Digest(action, vault: vault, nonce: nonce, expiresAfter: expires, isMainnet: c["mainnet"].bool!)
            XCTAssertEqual(Hex.encode(digest, prefix: false), c["digest"].str, "digest \(name)")
            let sig = w.sign(digest: digest)
            XCTAssertEqual(Hex.encode(sig.r, prefix: false), c["r"].str, "r \(name)")
            XCTAssertEqual(Hex.encode(sig.s, prefix: false), c["s"].str, "s \(name)")
            XCTAssertEqual(String(sig.v), c["v"].str, "v \(name)")
        }
    }

    func testUserSigned() throws {
        let w = try HLWallet(privateKeyHex: v["privateKey"].str)
        for c in v["user"].array {
            let a = c["action"]
            let name = c["name"].str
            let mainnet = a["hyperliquidChain"].str == "Mainnet"
            let action: UserSignedAction
            switch name {
            case "usdSend": action = HLAction.usdSend(destination: a["destination"].str, amount: a["amount"].str, time: UInt64(a["time"].int64!), mainnet: mainnet)
            case "withdraw": action = HLAction.withdraw(destination: a["destination"].str, amount: a["amount"].str, time: UInt64(a["time"].int64!), mainnet: mainnet)
            case "classTransfer": action = HLAction.usdClassTransfer(amount: a["amount"].str, toPerp: a["toPerp"].bool!, nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "spotSend": action = HLAction.spotSend(destination: a["destination"].str, token: a["token"].str, amount: a["amount"].str, time: UInt64(a["time"].int64!), mainnet: mainnet)
            case "approveAgent": action = HLAction.approveAgent(agentAddress: a["agentAddress"].str, agentName: a["agentName"].str, nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "sendAsset": action = HLAction.sendAsset(destination: a["destination"].str, sourceDex: a["sourceDex"].str, destinationDex: a["destinationDex"].str,
                                                          token: a["token"].str, amount: a["amount"].str, fromSubAccount: a["fromSubAccount"].str,
                                                          nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "setAbstraction": action = HLAction.userSetAbstraction(user: a["user"].str, abstraction: a["abstraction"].str, nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "cDeposit": action = HLAction.stakingDeposit(wei: UInt64(a["wei"].int64!), nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "cWithdraw": action = HLAction.stakingWithdraw(wei: UInt64(a["wei"].int64!), nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
            case "tokenDelegate", "tokenUndelegate":
                action = HLAction.tokenDelegate(validator: a["validator"].str, wei: UInt64(a["wei"].int64!), isUndelegate: a["isUndelegate"].bool!,
                                                nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
                // What the exchange and an external wallet get.
                XCTAssertEqual(try JSON.parse(Data(action.action.json().utf8))["wei"].int64, a["wei"].int64)
                XCTAssertEqual(try JSON.parse(Data(action.typedDataJSON().utf8))["message"]["isUndelegate"].bool, a["isUndelegate"].bool)
            case "sendToEvm":
                action = HLAction.sendToEvmWithData(token: a["token"].str, amount: a["amount"].str, sourceDex: a["sourceDex"].str,
                                                    destinationRecipient: a["destinationRecipient"].str,
                                                    destinationChainId: UInt64(a["destinationChainId"].int64!), gasLimit: UInt64(a["gasLimit"].int64!),
                                                    nonce: UInt64(a["nonce"].int64!), mainnet: mainnet)
                let td = try JSON.parse(Data(action.typedDataJSON().utf8))
                XCTAssertEqual(td["message"]["data"].str, "0x")
            case "approveAgentArb":
                action = HLAction.approveAgent(agentAddress: a["agentAddress"].str, agentName: a["agentName"].str,
                                               nonce: UInt64(a["nonce"].int64!), mainnet: mainnet, chainId: 0xa4b1)
                XCTAssertEqual(action.action["signatureChainId"]?.json(), "\"0xa4b1\"")
                // Typed data JSON for the wallet must be valid and carry the domain chain id.
                let td = try JSON.parse(Data(action.typedDataJSON().utf8))
                XCTAssertEqual(td["domain"]["chainId"].int, 42161)
                XCTAssertEqual(td["primaryType"].str, "HyperliquidTransaction:ApproveAgent")
                XCTAssertEqual(td["message"]["agentName"].str, "Hype iOS")
                XCTAssertEqual(td["types"]["HyperliquidTransaction:ApproveAgent"].array.count, 4)
            default: XCTFail("unknown \(name)"); continue
            }
            let digest = HLSigning.userSignedDigest(action)
            XCTAssertEqual(Hex.encode(digest, prefix: false), c["digest"].str, "digest \(name)")
            let sig = w.sign(digest: digest)
            XCTAssertEqual(Hex.encode(sig.r, prefix: false), c["r"].str, "r \(name)")
            XCTAssertEqual(Hex.encode(sig.s, prefix: false), c["s"].str, "s \(name)")
            XCTAssertEqual(String(sig.v), c["v"].str, "v \(name)")
            // Round-trip through the wallet hex format.
            let hex = Hex.encode(sig.r + sig.s + [UInt8(sig.v - 27)])
            XCTAssertEqual(HLSignature(hex: hex), sig)
        }
    }

    func testWire() {
        for pair in v["wire"].array {
            XCTAssertEqual(HLNum.wire(pair[0].dbl), pair[1].str)
        }
    }

    func testPriceRounding() {
        XCTAssertEqual(HLNum.wire(HLNum.roundPrice(1234.567, szDecimals: 4, isSpot: false)), "1234.6")
        XCTAssertEqual(HLNum.wire(HLNum.roundPrice(123456.7, szDecimals: 5, isSpot: false)), "123457")
        XCTAssertEqual(HLNum.wire(HLNum.roundPrice(0.000123456, szDecimals: 0, isSpot: false)), "0.000123")
        XCTAssertEqual(HLNum.wire(HLNum.roundPrice(0.000123456, szDecimals: 0, isSpot: true)), "0.00012346")
        XCTAssertEqual(HLNum.wire(HLNum.roundSize(0.123456, szDecimals: 3)), "0.123")
    }

    /// Sizes typed with exactly the market's decimals must not lose a step when rounded down.
    func testRoundDownKeepsExactInput() {
        for places in 1...5 {
            let n = pow(10.0, Double(places))
            for i in stride(from: 1, through: 20_000, by: 7) {
                let expected = Decimal(i) / pow(Decimal(10), places)
                XCTAssertEqual(HLNum.roundSize(Double(i) / n, szDecimals: places), expected, "\(i) / 10^\(places)")
            }
        }
        XCTAssertEqual(HLNum.wire(HLNum.roundSize(0.29, szDecimals: 2)), "0.29")
        XCTAssertEqual(HLNum.wire(HLNum.roundSize(0.299, szDecimals: 2)), "0.29")
        XCTAssertEqual(HLNum.wire(HLNum.round(0.00001, places: 5, mode: .down)), "0.00001")   // "1e-05" in Swift
        XCTAssertEqual(HLNum.wire(HLNum.round(2.5e-7, places: 8, mode: .down)), "0.00000025")
        XCTAssertEqual(HLNum.wire(HLNum.round(2e16, places: 2, mode: .down)), "20000000000000000")     // "2e+16"
        XCTAssertEqual(ERC20.baseUnits(1.13, decimals: 6), 1_130_000)
    }

    func testMsgPackInts() {
        XCTAssertEqual(MP.int(127).pack(), [0x7f])
        XCTAssertEqual(MP.int(128).pack(), [0xcc, 0x80])
        XCTAssertEqual(MP.int(1_700_000_000_000).pack(), [0xcf, 0, 0, 0x01, 0x8b, 0xcf, 0xe5, 0x68, 0x00])
        XCTAssertEqual(MP.int(-1).pack(), [0xff])
        XCTAssertEqual(MP.int(-100).pack(), [0xd0, 0x9c])
    }

    func testDepositCalldata() {
        XCTAssertEqual(Hex.encode(ERC20.transferSelector), "0xa9059cbb")
        XCTAssertEqual(Hex.encode(ERC20.balanceOfSelector), "0x70a08231")
        XCTAssertEqual(ERC20.baseUnits(12.5, decimals: 6), 12_500_000)
        XCTAssertEqual(ERC20.baseUnits(5.1234567, decimals: 6), 5_123_456)
        XCTAssertEqual(ERC20.transferData(to: HLBridge.mainnetBridge, amount: 12_500_000),
                       "0xa9059cbb0000000000000000000000002df1c51e09aecf9cacb7bc98cb1742757f163df70000000000000000000000000000000000000000000000000000000000bebc20")
    }

    func testJSONIntegersOutOfRange() {
        XCTAssertNil(JSON.number(1e30).int)
        XCTAssertNil(JSON.number(1e30).int64)
        XCTAssertNil(JSON.string("inf").int)
        XCTAssertNil(JSON.string("nan").int)
        XCTAssertEqual(JSON.number(42).int, 42)
        XCTAssertEqual(JSON.string("42.9").int, 42)
        XCTAssertEqual(JSON.number(1_700_000_000_000).int64, 1_700_000_000_000)
    }

    /// Byte for byte the transaction built with eth_account / eth_abi, which the live contract accepted in a
    /// simulation (tools/gen_cctp_vector.py).
    func testCCTPDeposit() throws {
        let c = v["cctpDeposit"]
        let w = try HLWallet(privateKeyHex: v["privateKey"].str)
        let a = CCTPDeposit.Authorization(from: w.address, value: UInt64(c["value"].dbl), validAfter: UInt64(c["validAfter"].dbl),
                                          validBefore: UInt64(c["validBefore"].dbl), nonce: try XCTUnwrap(Hex.decode(c["nonce"].str)))
        XCTAssertEqual(Hex.encode(a.digest), c["digest"].str)
        let sig = try XCTUnwrap(HLSignature(hex: c["signature"].str))
        XCTAssertEqual(w.sign(digest: a.digest), sig)
        XCTAssertEqual(sig.recoverAddress(digest: a.digest), w.address.lowercased())
        XCTAssertEqual(Hex.encode(CCTPDeposit.hookData(recipient: w.address)), c["hookData"].str)
        XCTAssertEqual(CCTPDeposit.calldata(a, signature: sig), c["calldata"].str)
        XCTAssertEqual(ERC20.approveData(spender: CCTPDeposit.tokenMessenger, amount: a.value), c["approve"].str)
        XCTAssertEqual(CCTPDeposit.burnCalldata(value: a.value, recipient: w.address), c["burn"].str)
        XCTAssertEqual(ERC20.allowanceData(owner: w.address, spender: w.address).prefix(10), "0xdd62ed3e")
        // USDC's own DOMAIN_SEPARATOR on Arbitrum.
        XCTAssertEqual(Hex.encode(EIP712.domainSeparator(name: "USD Coin", version: "2", chainId: 42161, verifyingContract: HLBridge.arbitrumUSDC)),
                       "0x08d11903f8419e68b1b8721bcbe2e9fc68569122a77ef18c216f10b3b5112c78")
        let typed = try JSON.parse(Data(a.typedDataJSON().utf8))
        XCTAssertEqual(typed["message"]["value"].str, "12500000")
        XCTAssertEqual(typed["message"]["to"].str, CCTPDeposit.extensionContract)
    }

    func testJSONEncoding() {
        let m = MP.map([("a", .int(1)), ("b", .str("x\"y")), ("c", .arr([.bool(true), .null]))])
        XCTAssertEqual(m.json(), "{\"a\":1,\"b\":\"x\\\"y\",\"c\":[true,null]}")
    }

    // MARK: Market flow (aggr.trade)

    func testMarketFlowMarkets() {
        let products: Set<String> = ["BINANCE_FUTURES:btcusdt", "BYBIT:BTCUSDT", "BYBIT:BTCUSDT-SPOT", "HUOBI:BTC-USDT", "OKEX:BTC-USDT-SWAP",
                                     "BINANCE:btcusdt", "COINBASE:BTC-USD", "HYPERLIQUID:BTC", "HYPERLIQUID:kSHIB", "HYPERLIQUID:xyz:NVDA", "BINANCE:shibusdt"]
        XCTAssertEqual(MarketFlow.markets(.liquidations, coin: "BTC", base: "BTC", products: products),
                       ["BINANCE_FUTURES:btcusdt", "BYBIT:BTCUSDT", "OKEX:BTC-USDT-SWAP"])
        XCTAssertEqual(MarketFlow.markets(.spot, coin: "BTC", base: "BTC", products: products), ["BINANCE:btcusdt", "COINBASE:BTC-USD"])
        XCTAssertEqual(MarketFlow.base(ofPerp: "kSHIB"), "SHIB")
        XCTAssertEqual(MarketFlow.base(ofPerp: "HYPE"), "HYPE")
        XCTAssertNil(MarketFlow.base(ofPerp: "xyz:NVDA"))
        XCTAssertEqual(MarketFlow.markets(.spot, coin: "kSHIB", base: "SHIB", products: products), ["BINANCE:shibusdt"])
        XCTAssertEqual(MarketFlow.markets(.hyperliquid, coin: "xyz:NVDA", base: nil, products: products), ["HYPERLIQUID:xyz:NVDA"])
        XCTAssertEqual(MarketFlow.markets(.liquidations, coin: "xyz:NVDA", base: nil, products: products), [])
        XCTAssertEqual(MarketFlow.url(from: 1000, to: 2000, barMs: 60_000, markets: ["A:b", "C:d-E_F"])?.absoluteString,
                       "https://api.aggr.trade/historical/1000/2000/60000/A%3Ab%2BC%3Ad-E_F")
    }

    func testMarketFlowParse() throws {
        // Shape of a real response: closed bars as arrays (null = no liquidation data), the last seconds as objects in ms.
        let json = """
        {"format":"point","columns":{"time":0,"cbuy":1,"close":2,"csell":3,"high":4,"lbuy":5,"low":6,"lsell":7,"market":8,"open":9,"vbuy":10,"vsell":11},
        "results":[[3600,1,10,1,11,5.5,9,2,"A:x",10,100,40],[3600,1,10,1,11,null,9,null,"B:y",10,10,30],[7200,1,10,1,11,1,9,0,"A:x",10,50,60],
        {"time":7215000,"market":"A:x","cbuy":1,"csell":1,"vbuy":5,"vsell":1.5,"lbuy":2,"lsell":3,"open":1,"high":1,"low":1,"close":1}]}
        """
        let bars = try MarketFlow.parse(Data(json.utf8), barMs: 3_600_000)
        XCTAssertEqual(bars["A:x"]?[7_200_000], FlowBar(t: 7_200_000, buy: 55, sell: 61.5, liqShorts: 3, liqLongs: 3))
        XCTAssertEqual(bars["B:y"]?[3_600_000], FlowBar(t: 3_600_000, buy: 10, sell: 30))
        let sum = MarketFlow.sum(bars, markets: ["A:x", "B:y"])
        XCTAssertEqual(sum, [FlowBar(t: 3_600_000, buy: 110, sell: 70, liqShorts: 5.5, liqLongs: 2),
                             FlowBar(t: 7_200_000, buy: 55, sell: 61.5, liqShorts: 3, liqLongs: 3)])
        XCTAssertEqual(try MarketFlow.parse(Data(#"{"format":"point","results":[]}"#.utf8), barMs: 60_000).count, 0)
        XCTAssertThrowsError(try MarketFlow.parse(Data(#"{"error":"3d timeframe isn't supported"}"#.utf8), barMs: 60_000))
        XCTAssertThrowsError(try MarketFlow.parse(Data("<html>".utf8), barMs: 60_000))
    }

    func testMarketFlowAlign() {
        let day = 86_400_000.0
        let bars = [FlowBar(t: 2 * day, buy: 5, sell: 1), FlowBar(t: 3 * day, buy: 1, sell: 3), FlowBar(t: 5 * day, buy: 10)]
        // Before the first bar: nil. A covered candle without trades: zero. A candle after the last refresh: nil.
        let a = MarketFlow.align(bars, opens: [1, 2, 3, 4, 5, 6].map { $0 * day }, covered: 0...(5.5 * day))
        XCTAssertEqual(MarketFlow.cvd(a, daily: false), [nil, 4, 2, 2, 12, nil])
        XCTAssertEqual(MarketFlow.cvd(a, daily: true), [nil, 4, -2, 0, 10, nil])
        // Two-day candles add up their days; bars before the first candle are ignored.
        let b = MarketFlow.align(bars, opens: [3 * day, 5 * day], covered: 0...(6 * day))
        XCTAssertEqual(MarketFlow.cvd(b, daily: false), [-2, 8])
        // A candle that starts before the loaded range would be incomplete: nil.
        let c = MarketFlow.align(bars, opens: [2 * day, 4 * day], covered: (3 * day)...(6 * day))
        XCTAssertEqual(MarketFlow.cvd(c, daily: false), [nil, 10])
        XCTAssertEqual(MarketFlow.align([], opens: [day], covered: 0...day), [nil])
        XCTAssertEqual(MarketFlow.align(bars, opens: [], covered: 0...day), [])
    }

    // MARK: Closed trades and one-second candles

    func testClosedTrades() {
        func f(_ c: String, _ t: Double, _ start: Double, _ size: Double, _ pnl: Double, _ fee: Double) -> TradeFill {
            TradeFill(coin: c, time: t, startPosition: start, size: size, closedPnl: pnl, fee: fee)
        }
        let trades = TradeStats.closedTrades([
            f("A", 1, 0, 2, 0, 1), f("B", 2, 0, -1, 0, 0.5), f("A", 3, 2, -1, 10, 1),   // A: partly closed
            f("A", 4, 1, -1, 5, 1),                                                        // A closed: 15 − 3
            f("B", 5, -1, 3, -4, 0.5),                                                     // B turned to long: −4 − 1
            f("B", 6, 2, -2, 3, 1),                                                        // B closed: 3 − 1
            f("C", 7, 5, -5, -7, 1),                                                       // opened before the first fill
            f("A", 8, 0, 1, 0, 1),                                                         // still open
        ])
        XCTAssertEqual(trades, [ClosedTrade(coin: "A", closedAt: 4, pnl: 12), ClosedTrade(coin: "B", closedAt: 5, pnl: -5),
                                ClosedTrade(coin: "B", closedAt: 6, pnl: 2), ClosedTrade(coin: "C", closedAt: 7, pnl: -8)])
        let s = TradeStats(trades)
        XCTAssertEqual(s.count, 4); XCTAssertEqual(s.wins, 2); XCTAssertEqual(s.net, 1)
        XCTAssertEqual(s.winRate, 0.5); XCTAssertEqual(s.averageWin, 7); XCTAssertEqual(s.averageLoss, 6.5)
        XCTAssertEqual(try XCTUnwrap(s.profitFactor), 14.0 / 13.0, accuracy: 1e-12)
        XCTAssertNil(TradeStats([]).winRate); XCTAssertNil(TradeStats([]).profitFactor)
    }

    func testSecondBars() {
        var b = SecondBars(limit: 10)
        b.add(timeMs: 1_200, px: 10, sz: 1)
        b.add(timeMs: 1_900, px: 12, sz: 2)
        b.add(timeMs: 4_000, px: 11, sz: 1)
        XCTAssertEqual(b.bars, [.init(t: 1000, o: 10, h: 12, l: 10, c: 12, v: 3), .init(t: 2000, o: 12, h: 12, l: 12, c: 12, v: 0),
                                .init(t: 3000, o: 12, h: 12, l: 12, c: 12, v: 0), .init(t: 4000, o: 11, h: 11, l: 11, c: 11, v: 1)])
        // A late trade widens its own second and leaves the close alone.
        b.add(timeMs: 1_500, px: 9, sz: 1)
        XCTAssertEqual(b.bars[0], .init(t: 1000, o: 10, h: 12, l: 9, c: 12, v: 4))
        b.add(timeMs: 500, px: 9, sz: 1)            // before the first candle: ignored
        XCTAssertEqual(b.bars.count, 4)
        for s in 5...20 { b.add(timeMs: Double(s) * 1000, px: 10, sz: 1) }
        XCTAssertLessThanOrEqual(b.bars.count, 11)
        XCTAssertEqual(b.bars.last?.t, 20_000)
        // Nothing for longer than the whole buffer: starts over.
        b.add(timeMs: 100_000, px: 10, sz: 1)
        XCTAssertEqual(b.bars.count, 1)
    }

    func testTradeBars() {
        var b = TradeBars(size: .ticks(2))
        b.add(.init(time: 100, px: 10, sz: 1))
        XCTAssertEqual(b.filled, 1)
        b.add(.init(time: 100, px: 12, sz: 2))
        b.add(.init(time: 100, px: 11, sz: 1))              // same millisecond: the next candle gets its own time
        XCTAssertEqual(b.bars, [.init(t: 100, o: 10, h: 12, l: 10, c: 12, v: 3), .init(t: 101, o: 11, h: 11, l: 11, c: 11, v: 1)])
        b.add(.init(time: 900, px: 9, sz: 1, afterGap: true))   // the unfinished candle stays as it was
        b.add(.init(time: 950, px: 8, sz: 1))
        XCTAssertEqual(b.bars.count, 3)
        XCTAssertEqual(b.bars.last, .init(t: 900, o: 9, h: 9, l: 8, c: 8, v: 2))

        var v = TradeBars(size: .volume(100), limit: 10)
        v.add(.init(time: 1, px: 10, sz: 6))
        v.add(.init(time: 2, px: 10, sz: 5))                // 110 of 100: full
        v.add(.init(time: 3, px: 10, sz: 500))              // one large trade is one candle
        v.add(.init(time: 4, px: 10, sz: 1))
        XCTAssertEqual(v.bars.map(\.v), [11, 500, 1])
        XCTAssertEqual(v.filled, 10)
        for i in 5...60 { v.add(.init(time: Double(i), px: 10, sz: 20)) }
        XCTAssertLessThanOrEqual(v.bars.count, 11)
    }
}
