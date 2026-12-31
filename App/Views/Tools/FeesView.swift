import SwiftUI
import HyperCore

/// What the account pays per trade, how the rate adds up, and what would lower it.
struct FeesView: View {
    @Environment(AppModel.self) private var model
    @State private var info: ReferralInfo?
    @State private var loading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let f = model.feeInfo {
                    rates(f)
                    makeup(f)
                    staking(f)
                    volume(f)
                    others
                } else if model.account == nil {
                    EmptyState(text: L("Connect an account in Settings to see its fees"), icon: "person.crop.circle.badge.plus")
                } else if loading {
                    ProgressView().padding(.top, 60)
                } else {
                    EmptyState(text: L("Could not load the fees. Pull down to try again."), icon: "exclamationmark.triangle")
                }
            }
            .padding(12)
        }
        .themedBackground()
        .screenBar(L("Fees"))
        .refreshable { await load() }
        .task(id: model.userAddress) { await load() }
    }

    private func load() async {
        loading = true
        async let a: Void = model.refreshFees()
        async let b = model.loadReferral()
        let (_, r) = await (a, b)
        if let r { info = r }
        loading = false
    }

    // MARK: Now

    private func rates(_ f: FeeInfo) -> some View {
        let r = f.effective
        return Card {
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text(L("Your rates")).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("Taker")).font(.caption).foregroundStyle(Color.hlMuted)
                    Text(L("Maker")).font(.caption).foregroundStyle(Color.hlMuted)
                }
                rateRow(L("Perps"), r.taker, r.maker)
                rateRow(L("Spot"), r.spotTaker, r.spotMaker)
            }
            if f.volume > 0 {
                Divider()
                HStack {
                    Text(L("At your pace, for 30 days ≈")).font(.caption).foregroundStyle(Color.hlMuted)
                    Spacer()
                    Text(Fmt.usd(f.monthlyFees(stakingDiscount: f.stakingDiscount))).font(.system(size: 13, weight: .medium, design: .monospaced))
                }
            }
        }
    }

    private func rateRow(_ title: String, _ taker: Double, _ maker: Double) -> some View {
        GridRow {
            Text(title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Text(FeesView.pct(taker)).font(.system(size: 17, weight: .bold, design: .monospaced))
            Text(FeesView.pct(maker)).font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundStyle(maker < 0 ? Color.hlGreen : .primary)
        }
    }

    // MARK: Where it comes from

    private func makeup(_ f: FeeInfo) -> some View {
        let tier = f.volumeTiers.indices.contains(f.tierIndex) ? f.volumeTiers[f.tierIndex] : nil
        return Card {
            Text(L("How it adds up (perps)")).font(.headline)
            if let tier {
                line(L("Standard rate, volume tier {0}", f.tierIndex), "\(Self.pct(tier.taker)) / \(Self.pct(tier.maker))")
            }
            line(f.countedHype > 0 ? L("Staking: {0} HYPE", Fmt.num(f.countedHype, 2)) : L("Staking"), Self.discount(f.stakingDiscount),
                 f.stakingDiscount > 0 ? .hlGreen : .hlMuted)
            line(info?.referredBy.map { L("Referral code {0}", $0) } ?? L("Referral code"), Self.discount(f.referral),
                 f.referral > 0 ? .hlGreen : .hlMuted)
            Divider()
            line(L("You pay"), "\(Self.pct(f.effective.taker)) / \(Self.pct(f.effective.maker))", .primary, bold: true)
            if let note = referralNote(f) {
                Text(note).font(.caption2).foregroundStyle(Color.hlMuted)
            }
            if f.referral == 0, let info, info.referredBy == nil, info.cumVlm < FeeInfo.referralLimit, model.activeSubAccount == nil {
                NavigationLink { ReferralsView() } label: {
                    Label(L("Enter a referral code"), systemImage: "person.2.wave.2").font(.subheadline.weight(.medium))
                }
            }
            if let link = f.link { Text(linkNote(link)).font(.caption2).foregroundStyle(Color.hlMuted) }
        }
    }

    private func referralNote(_ f: FeeInfo) -> String? {
        if model.activeSubAccount != nil { return L("The referral discount does not apply to sub-accounts.") }
        guard let info else { return nil }
        let limit = Fmt.compactUsd(FeeInfo.referralLimit)
        if f.referral > 0 { return L("The referral discount lasts for the first {0} of volume; you have traded {1}.", limit, Fmt.compactUsd(info.cumVlm)) }
        if info.cumVlm >= FeeInfo.referralLimit { return L("The referral discount has ended: it lasts for the first {0} of volume.", limit) }
        if info.referredBy == nil { return L("A referral code gives {0} for the first {1} of volume.", Self.discount(f.referralOffer), limit) }
        return nil
    }

    private func linkNote(_ l: FeeInfo.Link) -> String {
        let a = Address.short(l.address)
        switch l.kind {
        case "stakingUser": return L("Your stake gives its discount to the linked trading account {0}.", a)
        case "tradingUser": return L("The staking discount comes from the linked staking account {0}.", a)
        default: return L("The link with the staking account {0} waits for its confirmation.", a)
        }
    }

    // MARK: Ways to pay less

    private func staking(_ f: FeeInfo) -> some View {
        let now = f.stakingTiers.last { $0.discount <= f.stakingDiscount + 1e-9 }
        let paid = f.monthlyFees(stakingDiscount: f.stakingDiscount)
        return Card {
            Text(L("Less with staking")).font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 7) {
                GridRow {
                    Text("HYPE").frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("Discount"))
                    Text(L("Taker"))
                    Text(L("Maker"))
                    if f.volume > 0 { Text(L("Saves / 30 d")) }
                }
                .font(.caption2).foregroundStyle(Color.hlMuted)
                ForEach(f.stakingTiers) { t in
                    let r = f.rates(stakingDiscount: t.discount)
                    GridRow {
                        HStack(spacing: 4) {
                            Text("> " + Fmt.num(t.hype, 0))
                            if t == now { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.discount(t.discount))
                        Text(Self.pct(r.taker))
                        Text(Self.pct(r.maker))
                        if f.volume > 0 {
                            let saves = paid - f.monthlyFees(stakingDiscount: t.discount)
                            Text(saves > 0 ? Fmt.usd(saves, saves < 100 ? 2 : 0) : "—").foregroundStyle(saves > 0 ? Color.hlGreen : Color.hlMuted)
                        }
                    }
                    .font(.system(size: 12, weight: t == now ? .bold : .regular, design: .monospaced))
                    .foregroundStyle(t == now ? Color.hlAccent : .primary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            NavigationLink { StakingView() } label: {
                Label(L("Open staking"), systemImage: "lock.square.stack").font(.subheadline.weight(.medium))
            }
            Text(L("Only HYPE delegated to a validator counts. The exchange updates the discount once a day, so a new stake may not count at once. Savings are estimated from your volume of the last 14 days."))
                .font(.caption2).foregroundStyle(Color.hlMuted)
        }
    }

    private func volume(_ f: FeeInfo) -> some View {
        let i = f.tierIndex
        let next = f.volumeTiers.indices.contains(i + 1) ? f.volumeTiers[i + 1] : nil
        return Card {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Less with volume")).font(.headline)
                Spacer()
                Text(L("14 days: {0}", Fmt.compactUsd(f.volume))).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.hlMuted)
            }
            if let next, f.volume < next.volume {
                ProgressView(value: min(f.volume / next.volume, 1)).tint(Color.hlAccent)
                Text(L("{0} more in 14 days to the next tier", Fmt.compactUsd(next.volume - f.volume))).font(.caption2).foregroundStyle(Color.hlMuted)
            }
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow {
                    Text(L("Volume, 14 days")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("Taker"))
                    Text(L("Maker"))
                }
                .font(.caption2).foregroundStyle(Color.hlMuted)
                ForEach(Array(f.volumeTiers.enumerated()), id: \.element.id) { n, t in
                    let r = f.rates(in: t)
                    GridRow {
                        HStack(spacing: 4) {
                            Text(t.volume > 0 ? "> " + Fmt.compactUsd(t.volume) : L("Standard"))
                            if n == i { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.pct(r.taker))
                        Text(Self.pct(r.maker))
                    }
                    .font(.system(size: 12, weight: n == i ? .bold : .regular, design: .monospaced))
                    .foregroundStyle(n == i ? Color.hlAccent : .primary)
                }
            }
            Text(L("Rates with your discounts. Spot volume counts double, the volume of sub-accounts counts for the master account."))
                .font(.caption2).foregroundStyle(Color.hlMuted)
        }
    }

    private var others: some View {
        Card {
            Text(L("Other markets")).font(.headline)
            if let m = model.selectedMarket {
                let r = model.fees(for: m)
                line(L("{0}, open now", m.name), "\(Self.pct(r.taker)) / \(Self.pct(r.maker))")
            }
            Text(L("HIP-3 markets add the deployer's share, which usually doubles the fee; in growth mode it is 90% lower. Pairs of two stablecoins cost 80% less. The order form shows the rate of its market."))
                .font(.caption2).foregroundStyle(Color.hlMuted)
        }
    }

    // MARK: Pieces

    private func line(_ title: String, _ value: String, _ color: Color = .primary, bold: Bool = false) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(bold ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 13, weight: bold ? .bold : .medium, design: .monospaced)).foregroundStyle(color).lineLimit(1).fixedSize()
        }
    }

    /// Four digits: "0.0432%".
    static func pct(_ x: Double) -> String { Fmt.pct(x, 4, signed: false) }

    static func discount(_ x: Double) -> String { x > 0 ? "−" + Fmt.pct(x, 0, signed: false) : "—" }
}
