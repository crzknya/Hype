import Foundation
import HyperCore

// Vaults as on app.hyperliquid.xyz/vaults: the list comes from the stats server (the same file the web app
// loads), details / followers / history from /info, deposits and withdrawals are the `vaultTransfer` L1 action.

/// One row of the vault list.
struct VaultListItem: Identifiable, Hashable, Sendable {
    let address: String
    let name: String
    let leader: String
    let tvl: Double
    let apr: Double
    let isClosed: Bool
    /// "normal", "parent" (HLP) or "child" (HLP strategies, not deposited into directly).
    let relationship: String
    let created: Date
    /// Cumulative PnL points of the past month (the web's snapshot sparkline).
    let monthPnl: [Double]
    var id: String { address }

    /// Hyperliquid's own vaults (HLP and its strategies).
    var isProtocol: Bool { relationship != "normal" }
}

/// Decoding of the stats file: `[{apr, pnls: [[range, [str]]], summary: {...}}]`.
private struct VaultListRaw: Decodable {
    struct Summary: Decodable {
        struct Rel: Decodable { let type: String }
        let name: String
        let vaultAddress: String
        let leader: String
        let tvl: String
        let isClosed: Bool
        let relationship: Rel
        let createTimeMillis: Double
    }
    struct Range: Decodable {
        let name: String
        let values: [String]
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            name = try c.decode(String.self)
            values = (try? c.decode([String].self)) ?? []
        }
    }
    let apr: Double?
    let pnls: [Range]?
    let summary: Summary
}

struct VaultFollower: Identifiable, Hashable {
    let user: String
    let equity: Double
    let pnl: Double
    let allTimePnl: Double
    let days: Int
    let entry: Date?
    let lockupUntil: Date?
    var id: String { user }

    init(_ j: JSON) {
        user = j["user"].str.lowercased()
        equity = j["vaultEquity"].dbl
        pnl = j["pnl"].dbl
        allTimePnl = j["allTimePnl"].dbl
        days = j["daysFollowing"].int ?? 0
        entry = j["vaultEntryTime"].double.map { Date(timeIntervalSince1970: $0 / 1000) }
        lockupUntil = j["lockupUntil"].double.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

struct VaultDetails {
    let address: String
    let name: String
    let leader: String
    let description: String
    let apr: Double
    let leaderFraction: Double
    let leaderCommission: Double
    let followers: [VaultFollower]
    let me: VaultFollower?
    let maxWithdrawable: Double
    let maxDistributable: Double
    let isClosed: Bool
    let allowDeposits: Bool
    let alwaysCloseOnWithdraw: Bool
    let relationship: String
    /// Range ("day", "week", "month", "allTime") → (account value history, PnL history).
    let history: [String: (value: [(Date, Double)], pnl: [(Date, Double)])]

    init(_ j: JSON) {
        address = j["vaultAddress"].str.lowercased()
        name = j["name"].str
        leader = j["leader"].str.lowercased()
        description = j["description"].str
        apr = j["apr"].dbl
        leaderFraction = j["leaderFraction"].dbl
        leaderCommission = j["leaderCommission"].dbl
        followers = j["followers"].array.map(VaultFollower.init)
        me = j["followerState"].isNull ? nil : VaultFollower(j["followerState"])
        maxWithdrawable = j["maxWithdrawable"].dbl
        maxDistributable = j["maxDistributable"].dbl
        isClosed = j["isClosed"].bool ?? false
        allowDeposits = j["allowDeposits"].bool ?? true
        alwaysCloseOnWithdraw = j["alwaysCloseOnWithdraw"].bool ?? false
        relationship = j["relationship"]["type"].string ?? "normal"
        var h: [String: (value: [(Date, Double)], pnl: [(Date, Double)])] = [:]
        for r in j["portfolio"].array {
            func pts(_ a: JSON) -> [(Date, Double)] {
                a.array.compactMap { p in p[0].double.map { (Date(timeIntervalSince1970: $0 / 1000), p[1].dbl) } }
            }
            h[r[0].str] = (pts(r[1]["accountValueHistory"]), pts(r[1]["pnlHistory"]))
        }
        history = h
    }

    var tvl: Double { history["day"]?.value.last?.1 ?? history["allTime"]?.value.last?.1 ?? 0 }
    var isProtocol: Bool { relationship != "normal" }
    /// Deposits are locked for 4 days in HLP, 1 day in user vaults.
    var lockupDays: Int { isProtocol ? 4 : 1 }
}

/// The user's deposit in a vault (`userVaultEquities`).
struct VaultEquity: Identifiable, Hashable {
    let address: String
    let equity: Double
    let lockedUntil: Date?
    var id: String { address }
}

@MainActor
@Observable
final class VaultStore {
    static let shared = VaultStore()

    var list: [VaultListItem] = []
    var loading = false
    var error: String?
    private var loadedAt: Date?
    private var loadedNetwork: HLNetwork?

    /// The stats file is large (~14 MB, every vault ever created); kept for 10 minutes.
    func loadList(network: HLNetwork, force: Bool = false) async {
        if !force, let t = loadedAt, loadedNetwork == network, Date().timeIntervalSince(t) < 600, !list.isEmpty { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let url = URL(string: "https://stats-data.hyperliquid.xyz/\(network.isMainnet ? "Mainnet" : "Testnet")/vaults")!
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw HLError(L("Could not load the vault list")) }
            list = try await Task.detached(priority: .userInitiated) { try Self.parse(data) }.value
            loadedAt = Date()
            loadedNetwork = network
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    nonisolated private static func parse(_ data: Data) throws -> [VaultListItem] {
        let raw = try JSONDecoder().decode([VaultListRaw].self, from: data)
        return raw.compactMap { r in
            let s = r.summary
            let month = r.pnls?.first { $0.name == "month" }?.values.compactMap(Double.init) ?? []
            return VaultListItem(address: s.vaultAddress.lowercased(), name: s.name, leader: s.leader.lowercased(),
                                 tvl: Double(s.tvl) ?? 0, apr: r.apr ?? 0, isClosed: s.isClosed,
                                 relationship: s.relationship.type,
                                 created: Date(timeIntervalSince1970: s.createTimeMillis / 1000), monthPnl: month)
        }
    }
}

extension AppModel {
    func vaultDetails(_ address: String) async throws -> VaultDetails {
        var extra: [(String, MP)] = [("vaultAddress", .str(address.lowercased()))]
        if let u = userAddress { extra.append(("user", .str(u))) }
        return VaultDetails(try await api.info(type: "vaultDetails", extra))
    }

    func myVaultEquities() async -> [VaultEquity] {
        guard let u = userAddress, let j = try? await api.info(type: "userVaultEquities", [("user", .str(u))]) else { return [] }
        return j.array.map {
            VaultEquity(address: $0["vaultAddress"].str.lowercased(), equity: $0["equity"].dbl,
                        lockedUntil: $0["lockedUntilTimestamp"].double.map { Date(timeIntervalSince1970: $0 / 1000) })
        }
    }

    /// Vaults the account leads.
    func leadingVaults() async -> [String] {
        guard let u = userAddress, let j = try? await api.info(type: "leadingVaults", [("user", .str(u))]) else { return [] }
        return j.array.map { $0["address"].str.lowercased() }
    }

    /// The vault's own account: positions, orders, fills (it trades like any account).
    func vaultPositions(_ address: String) async -> (positions: [Position], summary: AccountSummary) {
        guard let j = try? await api.info(type: "clearinghouseState", [("user", .str(address))]) else { return ([], AccountSummary()) }
        return (j["assetPositions"].array.map(Position.init).filter { $0.szi != 0 }, AccountSummary(j))
    }

    func vaultFills(_ address: String) async -> [Fill] {
        guard let j = try? await api.info(type: "userFills", [("user", .str(address)), ("aggregateByTime", .bool(true))]) else { return [] }
        return j.array.map(Fill.init)
    }

    func vaultOrders(_ address: String) async -> [OpenOrder] {
        guard let j = try? await api.info(type: "frontendOpenOrders", [("user", .str(address))]) else { return [] }
        return j.array.map(OpenOrder.init)
    }

    /// Deposit to / withdraw from a vault (amount in USDC). Signed by the account itself, never as a sub-account.
    func vaultTransfer(_ address: String, deposit: Bool, usd: Double) async throws {
        guard activeSubAccount == nil else {
            throw HLError(L("Switch back to the master account to move funds to or from vaults"))
        }
        let micro = Int64(ERC20.baseUnits(usd, decimals: 6))
        guard micro > 0 else { throw HLError(L("Enter an amount")) }
        try await submit(.map([
            ("type", .str("vaultTransfer")),
            ("vaultAddress", .str(address.lowercased())),
            ("isDeposit", .bool(deposit)),
            ("usd", .int(micro)),
        ]), vault: .some(nil))
        Task { await refreshAccount(); await refreshHistory() }
    }

    /// Leader settings: accept new deposits; close positions proportionally on every withdrawal.
    func vaultModify(_ address: String, allowDeposits: Bool?, alwaysCloseOnWithdraw: Bool?) async throws {
        try await submit(.map([
            ("type", .str("vaultModify")),
            ("vaultAddress", .str(address.lowercased())),
            ("allowDeposits", allowDeposits.map { .bool($0) } ?? .null),
            ("alwaysCloseOnWithdraw", alwaysCloseOnWithdraw.map { .bool($0) } ?? .null),
        ]), vault: .some(nil))
    }

    /// USDC that can go into a vault: the perps balance (spot USDC on unified accounts).
    var vaultDepositAvailable: Double {
        isUnified ? spotAvailable("USDC") : summary.withdrawable
    }
}
