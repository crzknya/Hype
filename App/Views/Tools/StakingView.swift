import SwiftUI
import HyperCore

/// HYPE staking (app.hyperliquid.xyz/staking): the balance, rewards, validators and history.
struct StakingView: View {
    @Environment(AppModel.self) private var model
    @State private var action: StakingAction?
    @State private var allEvents = false
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if model.account == nil {
                    EmptyState(text: L("Connect an account in Settings to stake HYPE"), icon: "person.crop.circle.badge.plus")
                } else if let s = model.staking {
                    summary(s)
                    if s.undelegated > 0 { idle(s) }
                    if !s.withdrawals.isEmpty { onTheWay(s) }
                    if !s.delegations.isEmpty { delegations(s) }
                    rules
                    if !s.events.isEmpty { history(s) }
                } else if failed {
                    EmptyState(text: L("Could not load staking. Pull down to try again."), icon: "exclamationmark.triangle")
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding(12)
        }
        .themedBackground()
        .screenBar(L("Staking"))
        .refreshable { await load() }
        .task(id: model.masterAddress) { await load() }
        .sheet(item: $action) { StakingSheet(action: $0) }
    }

    private func load() async {
        async let a = model.loadStaking()
        async let b: Void = model.loadValidators()
        async let c: Void = model.refreshFees()
        let (ok, _, _) = await (a, b, c)
        failed = !ok
    }

    // MARK: Cards

    private func summary(_ s: StakingInfo) -> some View {
        let hype = Double(s.delegated) / 1e8
        let price = model.spotPrice("HYPE")
        return Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Staked")).font(.caption).foregroundStyle(Color.hlMuted)
                    Text(Self.hype(hype) + " HYPE").font(.system(size: 24, weight: .bold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text("≈ " + Fmt.usd(hype * price)).font(.caption).foregroundStyle(Color.hlMuted)
                }
                Spacer()
                if let apr = averageApr(s) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(L("Per year ≈")).font(.caption).foregroundStyle(Color.hlMuted)
                        Text(Fmt.pct(apr, 2, signed: false)).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundStyle(Color.hlGreen)
                    }
                }
            }
            HStack {
                Stat(title: L("Earned, 30 days"), value: Self.hype(s.earned(days: 30)) + " HYPE")
                Spacer()
                Stat(title: L("Earned, total"), value: Self.hype(s.totalEarned) + " HYPE")
                Spacer()
                Stat(title: L("Fee discount"), value: FeesView.discount(model.feeInfo?.stakingDiscount ?? 0), align: .trailing)
            }
            if let next = model.feeInfo?.nextStakingTier(hype: hype) {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: min(hype / next.hype, 1)).tint(Color.hlAccent)
                    // The tier starts above its number.
                    Text(L("{0} HYPE more for {1} on fees", Self.hype(next.hype - hype + 0.01), FeesView.discount(next.discount)))
                        .font(.caption2).foregroundStyle(Color.hlMuted)
                }
            }
            PrimaryButton(title: L("Stake HYPE")) { action = .stake }
        }
    }

    /// Average rate of the validators, weighted by the stake; before the first stake, what the largest ones give.
    private func averageApr(_ s: StakingInfo) -> Double? {
        let byId = Dictionary(model.validators.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = s.delegations.compactMap { d in byId[d.validator].map { (d.hype, $0.apr) } }
        let total = mine.reduce(0) { $0 + $1.0 }
        if total > 0 { return mine.reduce(0) { $0 + $1.0 * $1.1 } / total }
        return model.validators.first { $0.active && $0.apr > 0 }?.apr
    }

    private func idle(_ s: StakingInfo) -> some View {
        Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("In the staking balance, not delegated")).font(.caption).foregroundStyle(Color.hlOrange)
                    Text(Self.hype(Double(s.undelegated) / 1e8) + " HYPE").font(.system(size: 15, weight: .semibold, design: .monospaced))
                }
                Spacer()
            }
            Text(L("It earns nothing and gives no discount until a validator has it.")).font(.caption2).foregroundStyle(Color.hlMuted)
            HStack(spacing: 8) {
                button(L("Delegate")) { action = .stake }
                button(L("To spot")) { action = .toSpot }
            }
        }
    }

    private func onTheWay(_ s: StakingInfo) -> some View {
        Card {
            Text(L("On the way to spot")).font(.headline)
            ForEach(s.withdrawals) { w in
                HStack {
                    Text(Self.hype(w.hype) + " HYPE").font(.system(size: 13, weight: .medium, design: .monospaced))
                    Spacer()
                    Text(L("arrives {0}", Fmt.dateTime(w.arrives))).font(.caption).foregroundStyle(Color.hlMuted)
                }
            }
        }
    }

    private func delegations(_ s: StakingInfo) -> some View {
        Card {
            Text(L("Your validators")).font(.headline)
            ForEach(s.delegations) { d in
                let v = model.validators.first { $0.id == d.validator }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(model.validatorName(d.validator)).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if let v, v.jailed || !v.active { Badge(text: v.jailed ? L("Jailed") : L("Inactive"), color: .hlRed) }
                        }
                        Text(Self.hype(d.hype) + " HYPE" + (v.map { " · " + Fmt.pct($0.apr, 2, signed: false) } ?? ""))
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.hlMuted)
                        if d.isLocked {
                            Label(L("locked until {0}", Fmt.dateTime(d.lockedUntil)), systemImage: "lock").font(.caption2).foregroundStyle(Color.hlOrange)
                        }
                    }
                    Spacer(minLength: 0)
                    button(L("Unstake")) { action = .unstake(d) }.fixedSize().disabled(d.isLocked)
                }
                if let v, v.jailed || !v.active {
                    Text(L("This validator is out of consensus and pays no rewards. Move the stake to another one.")).font(.caption2).foregroundStyle(Color.hlRed)
                }
                if d.id != s.delegations.last?.id { Divider() }
            }
        }
    }

    private var rules: some View {
        Card {
            Text(L("How it works")).font(.headline)
            rule("percent", L("Rewards come every day and are added to the stake by themselves."))
            rule("lock", L("HYPE given to a validator can be taken back after 1 day."))
            rule("clock", L("The way from staking to spot takes 7 days, and it cannot be cancelled or traded in that time."))
            rule("chart.line.downtrend.xyaxis", L("The price of HYPE can fall while it is locked."))
        }
    }

    private func rule(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Color.hlAccent).frame(width: 18)
            Text(text).font(.caption).foregroundStyle(Color.hlMuted)
        }
    }

    private func history(_ s: StakingInfo) -> some View {
        Card {
            Text(L("History")).font(.headline)
            ForEach(allEvents ? s.events : Array(s.events.prefix(6))) { e in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(e)).font(.system(size: 13)).lineLimit(1)
                        Text(Fmt.dateTime(e.time)).font(.caption2).foregroundStyle(Color.hlMuted)
                    }
                    Spacer()
                    Text(Self.hype(e.hype)).font(.system(size: 13, design: .monospaced))
                }
            }
            if s.events.count > 6 && !allEvents {
                Button(L("Show all ({0})", s.events.count)) { allEvents = true }.font(.caption.bold())
            }
        }
    }

    private func title(_ e: StakingInfo.Event) -> String {
        let name = e.validator.map { model.validatorName($0) } ?? ""
        switch e.kind {
        case .deposit: return L("From spot to staking")
        case .delegate: return L("Delegated to {0}", name)
        case .undelegate: return L("Taken back from {0}", name)
        case .withdrawStarted: return L("Sent to spot")
        case .withdrawDone: return L("Arrived on spot")
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.hlAccent)
    }

    /// Two digits, more for small amounts.
    static func hype(_ x: Double) -> String { Fmt.num(x, x > 0 && x < 1 ? 4 : 2) }
}

enum StakingAction: Identifiable, Hashable {
    case stake
    case unstake(StakingInfo.Delegation)
    case toSpot

    var id: String {
        switch self {
        case .stake: return "stake"
        case .unstake(let d): return "unstake-" + d.validator
        case .toSpot: return "toSpot"
        }
    }
}

/// Amount (and validator) for one staking operation.
struct StakingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let action: StakingAction
    @State private var amountText = ""
    @State private var validator: String?
    @State private var alsoToSpot = true
    @State private var busy = false
    @State private var lastError: String?
    @State private var walletUnanswered = false
    @State private var pending: PendingConfirm?

    var body: some View {
        let free = model.staking?.undelegated ?? 0
        let wei = StakingInfo.wei(Fmt.parse(amountText) ?? 0, limit: limit)
        let tooMuch = (Fmt.parse(amountText) ?? 0) * 1e8 > Double(limit) + 100
        let warning = self.warning
        let blocked = wei == 0 || tooMuch || warning != nil || (action == .stake && validator == nil)
        NavigationStack {
            Form {
                Section {
                    NumField(title: "HYPE", text: $amountText) {
                        Button("MAX") { amountText = Fmt.inputMax(Double(limit) / 1e8, 8) }.font(.caption.bold())
                    }
                    if action == .stake {
                        LabeledContent(L("On spot"), value: StakingView.hype(Double(model.spotHypeWei) / 1e8) + " HYPE")
                        if free > 0 { LabeledContent(L("Already in staking, used first"), value: StakingView.hype(Double(free) / 1e8) + " HYPE") }
                        tierButtons
                    } else {
                        LabeledContent(L("Available"), value: StakingView.hype(Double(limit) / 1e8) + " HYPE")
                    }
                    if tooMuch { Text(L("More than available")).font(.caption).foregroundStyle(Color.hlRed) }
                }

                switch action {
                case .stake: stakeSections(wei)
                case .unstake(let d): unstakeSection(d)
                case .toSpot:
                    Section {} footer: { Text(L("The HYPE arrives on spot {0}.", Fmt.dateTime(arrival))) }
                }

                WalletSessionSection(unanswered: walletUnanswered && !busy)
                if let warning {
                    Section { Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.hlOrange) }
                }
                Section {
                    if let lastError {
                        Label(lastError, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Color.hlRed)
                            .listRowBackground(Color.clear)
                    }
                    PrimaryButton(title: title, busy: busy, disabled: blocked) {
                        hideKeyboard()
                        pending = PendingConfirm(title: title, message: message(wei), button: title) { run(wei) }
                    }
                    .listRowBackground(Color.clear)
                } footer: {
                    if model.account?.kind == .wallet && signatures(wei) > 1 {
                        Text(L("The wallet will ask to sign {0} times.", signatures(wei)))
                    }
                }
            }
            .compactTop()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } } }
            .keyboardDoneToolbar()
            .confirmDialog($pending)
            .onAppear {
                // The validator already used; the first choice is left to the user.
                if validator == nil { validator = model.staking?.delegations.first?.validator }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    // MARK: Parts

    /// Fills in what is missing to a fee tier.
    @ViewBuilder
    private var tierButtons: some View {
        if let f = model.feeInfo {
            let have = Double(model.staking?.delegated ?? 0) / 1e8
            let reachable = f.stakingTiers.filter { $0.hype >= have }.prefix(3)
            if !reachable.isEmpty {
                HStack(spacing: 6) {
                    ForEach(reachable) { t in
                        // The tiers start above their number.
                        Button { amountText = Fmt.input(t.hype + 0.01 - have, 2) } label: {
                            VStack(spacing: 1) {
                                Text(FeesView.discount(t.discount)).font(.system(size: 13, weight: .bold))
                                Text("> " + Fmt.num(t.hype, 0)).font(.system(size: 10)).foregroundStyle(Color.hlMuted)
                            }
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.hlAccent)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func stakeSections(_ wei: UInt64) -> some View {
        let v = model.validators.first { $0.id == validator }
        let hype = Double(wei) / 1e8
        Section {
            NavigationLink { ValidatorPicker(selection: $validator) } label: {
                LabeledContent(L("Validator"), value: validator.map { model.validatorName($0) } ?? L("Choose"))
            }
            if let v {
                LabeledContent(L("Per year ≈"), value: Fmt.pct(v.apr, 2, signed: false) + (hype > 0 ? " · " + StakingView.hype(hype * v.apr) + " HYPE" : ""))
            }
            if let f = model.feeInfo, wei > 0 {
                let d = f.stakingTier(hype: Double(model.staking?.delegated ?? 0) / 1e8 + hype)?.discount ?? 0
                LabeledContent(L("Fee discount"), value: FeesView.discount(d))
                if d > f.stakingDiscount { LabeledContent(L("Your taker fee"), value: FeesView.pct(f.effective.taker) + " → " + FeesView.pct(f.rates(stakingDiscount: d).taker)) }
            }
        } footer: {
            Text(L("Can be taken back after 1 day; the way to spot then takes 7 days. Choose a validator you trust: the exchange does not cut stakes today, but a jailed validator pays no rewards."))
        }
    }

    private func unstakeSection(_ d: StakingInfo.Delegation) -> some View {
        Section {
            LabeledContent(L("Validator"), value: model.validatorName(d.validator))
            Toggle(L("Send to spot"), isOn: $alsoToSpot)
        } footer: {
            Text(alsoToSpot ? L("The HYPE arrives on spot {0}.", Fmt.dateTime(arrival))
                            : L("The HYPE stays in the staking balance at once: from there it can go to another validator."))
        }
    }

    // MARK: Values

    private var arrival: Date { Date().addingTimeInterval(StakingInfo.queue) }

    /// The most that can be entered, in wei.
    private var limit: UInt64 {
        switch action {
        case .stake: return model.spotHypeWei + (model.staking?.undelegated ?? 0)
        case .unstake(let d): return model.staking?.delegations.first { $0.validator == d.validator }?.wei ?? d.wei
        case .toSpot: return model.staking?.undelegated ?? 0
        }
    }

    private var title: String {
        switch action {
        case .stake: return L("Stake HYPE")
        case .unstake: return L("Unstake")
        case .toSpot: return L("Send to spot")
        }
    }

    private var warning: String? {
        if model.activeSubAccount != nil { return L("Staking works from the master account. Switch back to it first.") }
        if !(model.account?.kind.canTransfer ?? false) {
            return L("Staking is signed by the main wallet. An API wallet can only trade. Connect the wallet in Settings or do it on app.hyperliquid.xyz.")
        }
        if goesToSpot, (model.staking?.pendingCount ?? 0) >= StakingInfo.maxWithdrawals {
            return L("Only {0} withdrawals can be on their way at a time. Wait until the first one arrives.", StakingInfo.maxWithdrawals)
        }
        return nil
    }

    private var goesToSpot: Bool {
        switch action {
        case .stake: return false
        case .unstake: return alsoToSpot
        case .toSpot: return true
        }
    }

    private func signatures(_ wei: UInt64) -> Int {
        switch action {
        case .stake: return wei > (model.staking?.undelegated ?? 0) ? 2 : 1
        case .unstake: return alsoToSpot ? 2 : 1
        case .toSpot: return 1
        }
    }

    private func message(_ wei: UInt64) -> String {
        let hype = Fmt.input(Double(wei) / 1e8, 8) + " HYPE"
        switch action {
        case .stake: return L("{0} to {1}. Locked for 1 day, then 7 more days to spot.", hype, validator.map { model.validatorName($0) } ?? "")
        case .unstake(let d):
            return alsoToSpot ? L("{0} from {1}. On spot {2}.", hype, model.validatorName(d.validator), Fmt.dateTime(arrival))
                              : L("{0} from {1}. Stays in the staking balance.", hype, model.validatorName(d.validator))
        case .toSpot: return L("{0}. On spot {1}.", hype, Fmt.dateTime(arrival))
        }
    }

    private func run(_ wei: UInt64) {
        busy = true
        lastError = nil
        walletUnanswered = false
        Task {
            do {
                switch action {
                case .stake:
                    guard let validator else { break }
                    try await model.stake(wei: wei, to: validator)
                case .unstake(let d): try await model.unstake(wei: wei, from: d.validator, toSpot: alsoToSpot)
                case .toSpot: try await model.withdrawStaking(wei: wei)
                }
                model.show(.success, action == .stake ? L("Staked") : goesToSpot ? L("On the way to spot") : L("Taken back"))
                Haptics.success(enabled: model.haptics)
                dismiss()
            } catch {
                lastError = error.localizedDescription
                walletUnanswered = error is WalletTimeout
                model.show(.error, error.localizedDescription)
                Haptics.error(enabled: model.haptics)
                // The first of two steps may have gone through: what is left to do shows up in the amounts.
                await model.loadStaking()
            }
            busy = false
        }
    }
}

/// Validators to delegate to; those out of consensus are left out.
private struct ValidatorPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String?
    @AppStorage("validatorSort") private var sort = 0     // 0 rate, 1 stake

    var body: some View {
        let list = model.validators.filter { $0.active && !$0.jailed }
            .sorted { sort == 0 && $0.apr != $1.apr ? $0.apr > $1.apr : $0.stake > $1.stake }
        List {
            Section {
                Picker("", selection: $sort) {
                    Text(L("By yield")).tag(0)
                    Text(L("By stake")).tag(1)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(list) { v in
                    Button { selection = v.id; dismiss() } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(L("Stake {0} · commission {1} · uptime {2}", Fmt.compact(v.stake), Fmt.pct(v.commission, 1, signed: false),
                                       Fmt.pct(v.uptime, 1, signed: false)))
                                    .font(.caption2).foregroundStyle(Color.hlMuted).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            Spacer(minLength: 0)
                            Text(Fmt.pct(v.apr, 2, signed: false)).font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(Color.hlGreen)
                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.hlAccent).opacity(v.id == selection ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if list.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .listSectionSpacing(12)
        .compactTop()
        .navigationTitle(L("Validator"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.validators.isEmpty { await model.loadValidators() } }
    }
}
