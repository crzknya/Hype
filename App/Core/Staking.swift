import Foundation
import UIKit
import HyperCore

// MARK: - Fees

/// Fee rates of the account and what they are made of (`userFees`).
struct FeeInfo: Equatable {
    struct VolumeTier: Identifiable, Equatable {
        /// 14-day volume from which the tier applies.
        let volume: Double
        let taker, maker, spotTaker, spotMaker: Double
        var id: Double { volume }
    }

    struct StakingTier: Identifiable, Equatable {
        /// Delegated HYPE from which the discount applies.
        let hype: Double
        let discount: Double
        var id: Double { hype }
    }

    /// The discount of another account's stake (or this account's stake lent to another one).
    struct Link: Equatable {
        /// "requested", "tradingUser" (the stake is on `address`), "stakingUser" (the discount goes to `address`).
        let kind: String
        let address: String
    }

    /// The exchange counts stake in basis points of the 1B HYPE max supply.
    static let hypePerBps = 100_000.0
    /// The referral discount ends at this cumulative volume.
    static let referralLimit = 25_000_000.0

    let volumeTiers: [VolumeTier]
    let stakingTiers: [StakingTier]
    /// Perps and spot rates with the volume tier and the staking discount in them, without the referral discount.
    let taker, maker, spotTaker, spotMaker: Double
    let referral: Double
    /// What a referral code gives.
    let referralOffer: Double
    let stakingDiscount: Double
    /// Delegated HYPE the current discount is based on.
    let countedHype: Double
    let link: Link?
    /// Volume of the last 14 full days.
    let takerVolume, makerVolume: Double

    init?(_ j: JSON) {
        guard let taker = j["userCrossRate"].double, let maker = j["userAddRate"].double else { return nil }
        let s = j["feeSchedule"]
        self.taker = taker
        self.maker = maker
        spotTaker = j["userSpotCrossRate"].dbl
        spotMaker = j["userSpotAddRate"].dbl
        func tier(_ t: JSON, _ volume: Double) -> VolumeTier {
            VolumeTier(volume: volume, taker: t["cross"].dbl, maker: t["add"].dbl, spotTaker: t["spotCross"].dbl, spotMaker: t["spotAdd"].dbl)
        }
        volumeTiers = [tier(s, 0)] + s["tiers"]["vip"].array.map { tier($0, $0["ntlCutoff"].dbl) }
        stakingTiers = s["stakingDiscountTiers"].array
            .map { StakingTier(hype: $0["bpsOfMaxSupply"].dbl * Self.hypePerBps, discount: $0["discount"].dbl) }
            .filter { $0.discount > 0 }
            .sorted { $0.hype < $1.hype }
        referral = j["activeReferralDiscount"].dbl
        referralOffer = s["referralDiscount"].dbl
        stakingDiscount = j["activeStakingDiscount"]["discount"].dbl
        countedHype = j["activeStakingDiscount"]["bpsOfMaxSupply"].dbl * Self.hypePerBps
        let l = j["stakingLink"]
        link = l["type"].string.map { Link(kind: $0, address: l["stakingUser"].string ?? l["tradingUser"].str) }
        // The last entry is today, still incomplete.
        let days = j["dailyUserVlm"].array.dropLast().suffix(14)
        takerVolume = days.reduce(0) { $0 + $1["userCross"].dbl }
        makerVolume = days.reduce(0) { $0 + $1["userAdd"].dbl }
    }

    var volume: Double { takerVolume + makerVolume }

    /// The volume tier in force. Taken from the rate: the volume alone misses sub-accounts and spot, which counts double.
    var tierIndex: Int {
        let base = taker / max(1 - stakingDiscount, 0.01)
        return volumeTiers.indices.min { abs(volumeTiers[$0].taker - base) < abs(volumeTiers[$1].taker - base) } ?? 0
    }

    struct Rates { let taker, maker, spotTaker, spotMaker: Double }

    /// What the account pays now.
    var effective: Rates { rates(stakingDiscount: stakingDiscount) }

    /// The rates with another staking discount.
    func rates(stakingDiscount d: Double) -> Rates {
        let k = (1 - d) / max(1 - stakingDiscount, 0.01)
        return Rates(taker: Self.discounted(taker * k, referral), maker: maker > 0 ? Self.discounted(maker * k, referral) : maker,
                     spotTaker: Self.discounted(spotTaker * k, referral), spotMaker: spotMaker > 0 ? Self.discounted(spotMaker * k, referral) : spotMaker)
    }

    /// The rates in a volume tier with the current discounts.
    func rates(in t: VolumeTier) -> Rates {
        let d = 1 - stakingDiscount
        return Rates(taker: Self.discounted(t.taker * d, referral), maker: Self.discounted(t.maker * d, referral),
                     spotTaker: Self.discounted(t.spotTaker * d, referral), spotMaker: Self.discounted(t.spotMaker * d, referral))
    }

    /// Perps fees for 30 days at the pace of the last 14.
    func monthlyFees(stakingDiscount d: Double) -> Double {
        let r = rates(stakingDiscount: d)
        return (takerVolume * r.taker + makerVolume * r.maker) * 30 / 14
    }

    func stakingTier(hype: Double) -> StakingTier? { stakingTiers.last { hype > $0.hype } }
    func nextStakingTier(hype: Double) -> StakingTier? { stakingTiers.first { hype <= $0.hype } }

    private static func discounted(_ rate: Double, _ discount: Double) -> Double { rate * (1 - discount) }
}

// MARK: - Staking

struct Validator: Identifiable, Hashable {
    let id: String              // address
    let name: String
    let about: String
    let stake: Double           // HYPE
    let commission: Double
    let active: Bool
    let jailed: Bool
    /// Yearly rate for a delegator, after the commission.
    let apr: Double
    /// Share of the last month in consensus.
    let uptime: Double

    init(_ j: JSON) {
        id = j["validator"].str.lowercased()
        name = j["name"].str
        about = j["description"].str
        stake = j["stake"].dbl / 1e8
        commission = j["commission"].dbl
        active = j["isActive"].bool ?? false
        jailed = j["isJailed"].bool ?? false
        let stats = Dictionary(j["stats"].array.map { ($0[0].str, $0[1]) }, uniquingKeysWith: { $1 })
        apr = stats["day"]?["predictedApr"].dbl ?? 0
        uptime = stats["month"]?["uptimeFraction"].dbl ?? 0
    }
}

/// The account's staking balance (amounts in wei, HYPE × 1e8, as the exchange counts them).
struct StakingInfo {
    struct Delegation: Identifiable, Hashable {
        let validator: String
        let wei: UInt64
        /// A delegation can be taken back a day after the last one to the same validator.
        let lockedUntil: Date
        var id: String { validator }
        var hype: Double { Double(wei) / 1e8 }
        var isLocked: Bool { lockedUntil > Date() }
    }

    struct Event: Identifiable {
        enum Kind { case deposit, delegate, undelegate, withdrawStarted, withdrawDone }
        let id: Int
        let kind: Kind
        let time: Date
        let hype: Double
        let validator: String?
    }

    struct Withdrawal: Identifiable {
        let id: Int
        let hype: Double
        let arrives: Date
    }

    /// Time from the staking balance to spot.
    static let queue: TimeInterval = 7 * 86_400
    static let maxWithdrawals = 5

    let delegated: UInt64
    let undelegated: UInt64
    let pending: UInt64
    let pendingCount: Int
    let delegations: [Delegation]
    let events: [Event]
    let rewards: [(time: Date, hype: Double)]

    init(summary: JSON, delegations d: JSON, history h: JSON, rewards r: JSON) {
        delegated = Self.wei(summary["delegated"].str)
        undelegated = Self.wei(summary["undelegated"].str)
        pending = Self.wei(summary["totalPendingWithdrawal"].str)
        pendingCount = summary["nPendingWithdrawals"].int ?? 0
        delegations = d.array.map {
            Delegation(validator: $0["validator"].str.lowercased(), wei: Self.wei($0["amount"].str),
                       lockedUntil: Date(timeIntervalSince1970: $0["lockedUntilTimestamp"].dbl / 1000))
        }.sorted { $0.wei > $1.wei }
        events = h.array.enumerated().compactMap { i, e -> Event? in
            let time = Date(timeIntervalSince1970: e["time"].dbl / 1000)
            let x = e["delta"]
            if let a = x["cDeposit"]["amount"].double { return Event(id: i, kind: .deposit, time: time, hype: a, validator: nil) }
            if let a = x["delegate"]["amount"].double {
                return Event(id: i, kind: x["delegate"]["isUndelegate"].bool == true ? .undelegate : .delegate, time: time, hype: a,
                             validator: x["delegate"]["validator"].str.lowercased())
            }
            if let a = x["withdrawal"]["amount"].double {
                return Event(id: i, kind: x["withdrawal"]["phase"].str == "finalized" ? .withdrawDone : .withdrawStarted, time: time, hype: a, validator: nil)
            }
            return nil
        }.sorted { $0.time > $1.time }
        rewards = r.array.map { (Date(timeIntervalSince1970: $0["time"].dbl / 1000), $0["totalAmount"].dbl) }
    }

    /// Withdrawals still in the queue: each arrives 7 days after its start.
    var withdrawals: [Withdrawal] {
        events.filter { $0.kind == .withdrawStarted && $0.time.addingTimeInterval(Self.queue) > Date() }
            .map { Withdrawal(id: $0.id, hype: $0.hype, arrives: $0.time.addingTimeInterval(Self.queue)) }
            .sorted { $0.arrives < $1.arrives }
    }

    func earned(days: Double) -> Double {
        let since = Date().addingTimeInterval(-days * 86_400)
        return rewards.reduce(0) { $1.time >= since ? $0 + $1.hype : $0 }
    }

    var totalEarned: Double { rewards.reduce(0) { $0 + $1.hype } }

    static func wei(_ s: String) -> UInt64 {
        guard let d = Decimal(string: s, locale: Locale(identifier: "en_US_POSIX")), d > 0 else { return 0 }
        return NSDecimalNumber(decimal: d * 100_000_000).uint64Value
    }

    /// A typed amount in wei, never above `limit`. An amount a rounding error away from the limit means all of it:
    /// otherwise "MAX" would leave a few wei behind.
    static func wei(_ hype: Double, limit: UInt64) -> UInt64 {
        guard hype > 0, hype < 1e10 else { return 0 }
        let w = UInt64((hype * 1e8).rounded())
        return w + 100 >= limit ? limit : w
    }
}

extension AppModel {
    /// Spot HYPE that can go to staking, in wei.
    var spotHypeWei: UInt64 { UInt64(max(0, (spotAvailable("HYPE") * 1e8 + 0.001).rounded(.down))) }

    func validatorName(_ address: String) -> String {
        validators.first { $0.id == address }?.name ?? Address.short(address)
    }

    /// Staking belongs to the master account: sub-accounts have none.
    @discardableResult
    func loadStaking() async -> Bool {
        guard let user = masterAddress else { return false }
        let args: [(String, MP)] = [("user", .str(user))]
        async let s = try? await api.info(type: "delegatorSummary", args)
        async let d = try? await api.info(type: "delegations", args)
        async let h = try? await api.info(type: "delegatorHistory", args)
        async let r = try? await api.info(type: "delegatorRewards", args)
        let loaded = await (s, d, h, r)
        guard user == masterAddress, let summary = loaded.0, let delegations = loaded.1, let history = loaded.2, let rewards = loaded.3
        else { return false }
        staking = StakingInfo(summary: summary, delegations: delegations, history: history, rewards: rewards)
        stakingLoadedAt = Date()
        return true
    }

    func loadValidators() async {
        guard let j = try? await api.info(type: "validatorSummaries", []) else { return }
        validators = j.array.map(Validator.init).sorted { $0.stake > $1.stake }
    }

    private func loadValidatorsOnce() async {
        if validators.isEmpty { await loadValidators() }
    }

    /// For screens that show fees and staking: refreshes what is older than a minute.
    func refreshStakingIfOld() async {
        guard masterAddress != nil, Date().timeIntervalSince(stakingLoadedAt) > 60 || staking == nil else { return }
        async let a: Bool = loadStaking()
        async let b: Void = refreshFees()
        async let c: Void = loadValidatorsOnce()
        _ = await (a, b, c)
    }

    /// Delegates HYPE to a validator. What the staking balance lacks first comes from spot, so an external wallet
    /// may be asked to sign twice.
    func stake(wei: UInt64, to validator: String) async throws {
        try requireMasterAccount()
        guard let user = masterAddress, wei > 0 else { throw HLError(L("Enter an amount")) }
        let summary = try await api.info(type: "delegatorSummary", [("user", .str(user))])
        let free = StakingInfo.wei(summary["undelegated"].str)
        defer { refreshAfterStaking() }
        if wei > free {
            try await submitUser(HLAction.stakingDeposit(wei: wei - free, nonce: nextNonce(), mainnet: network.isMainnet, chainId: userSignChainId))
            try await waitUntilActive()
        }
        try await submitUser(HLAction.tokenDelegate(validator: validator, wei: wei, isUndelegate: false, nonce: nextNonce(),
                                                    mainnet: network.isMainnet, chainId: userSignChainId))
    }

    /// Takes HYPE back from a validator and, if asked, sends it on to spot (7 days).
    func unstake(wei: UInt64, from validator: String, toSpot: Bool) async throws {
        try requireMasterAccount()
        guard wei > 0 else { throw HLError(L("Enter an amount")) }
        if toSpot { try checkWithdrawalQueue() }
        defer { refreshAfterStaking() }
        try await submitUser(HLAction.tokenDelegate(validator: validator, wei: wei, isUndelegate: true, nonce: nextNonce(),
                                                    mainnet: network.isMainnet, chainId: userSignChainId))
        if toSpot {
            try await waitUntilActive()
            try await submitUser(HLAction.stakingWithdraw(wei: wei, nonce: nextNonce(), mainnet: network.isMainnet, chainId: userSignChainId))
        }
    }

    /// Sends undelegated HYPE of the staking balance to spot (7 days).
    func withdrawStaking(wei: UInt64) async throws {
        try requireMasterAccount()
        guard wei > 0 else { throw HLError(L("Enter an amount")) }
        try checkWithdrawalQueue()
        defer { refreshAfterStaking() }
        try await submitUser(HLAction.stakingWithdraw(wei: wei, nonce: nextNonce(), mainnet: network.isMainnet, chainId: userSignChainId))
    }

    private func checkWithdrawalQueue() throws {
        guard (staking?.pendingCount ?? 0) < StakingInfo.maxWithdrawals else {
            throw HLError(L("Only {0} withdrawals can be on their way at a time. Wait until the first one arrives.", StakingInfo.maxWithdrawals))
        }
    }

    /// The wallet app can only be opened from the foreground: the next signature waits until the user is back.
    private func waitUntilActive() async throws {
        while UIApplication.shared.applicationState != .active { try await Task.sleep(for: .milliseconds(300)) }
    }

    private func refreshAfterStaking() {
        Task {
            await loadStaking()
            await refreshAccount()
            await refreshHistory()
            await refreshFees()
        }
    }
}
