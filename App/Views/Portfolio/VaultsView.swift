import SwiftUI
import Charts
import HyperCore

/// Vault list as app.hyperliquid.xyz/vaults: protocol vaults (HLP), user vaults, the user's deposits and the
/// vaults they lead; search, sorting by TVL / APR / age, a minimum TVL.
struct VaultsView: View {
    @Environment(AppModel.self) private var model
    @State private var store = VaultStore.shared
    @State private var search = ""
    @State private var mine: [VaultEquity] = []
    @State private var leading: [String] = []
    @AppStorage("vaultsTab") private var tab = 0            // 0 all, 1 deposited, 2 leading
    @AppStorage("vaultsSort") private var sort = 0          // 0 TVL, 1 APR, 2 newest
    @AppStorage("vaultsMinTvl") private var minTvl = 10_000.0

    var body: some View {
        List {
            if !mine.isEmpty {
                Section {
                    HStack {
                        Stat(title: L("Your deposits"), value: Fmt.usd(mine.reduce(0) { $0 + $1.equity }))
                        Spacer()
                        Stat(title: L("Vaults"), value: "\(mine.count)", align: .trailing)
                    }
                }
                .listRowBackground(Color.hlCard)
            }
            Section {
                Picker("", selection: $tab) {
                    Text(L("All")).tag(0)
                    Text(L("Deposited")).tag(1)
                    if !leading.isEmpty { Text(L("Leading")).tag(2) }
                }
                .pickerStyle(.segmented)
                if tab == 0 {
                    HStack {
                        Menu {
                            Picker(L("Sort"), selection: $sort) {
                                Text("TVL").tag(0)
                                Text("APR").tag(1)
                                Text(L("Newest")).tag(2)
                            }
                        } label: {
                            Label(sort == 0 ? "TVL" : sort == 1 ? "APR" : L("Newest"), systemImage: "arrow.up.arrow.down").font(.caption)
                        }
                        Spacer()
                        Menu {
                            Picker(L("Min. TVL"), selection: $minTvl) {
                                Text(L("Any")).tag(0.0)
                                Text("$10K").tag(10_000.0)
                                Text("$100K").tag(100_000.0)
                                Text("$1M").tag(1_000_000.0)
                            }
                        } label: {
                            Label(minTvl > 0 ? "TVL ≥ \(Fmt.compactUsd(minTvl))" : L("Any TVL"), systemImage: "line.3.horizontal.decrease.circle")
                                .font(.caption)
                        }
                    }
                }
            }
            .listRowBackground(Color.hlCard)

            let rows = visible
            if tab == 0 && search.isEmpty {
                let protocolRows = rows.filter { $0.relationship == "parent" }
                if !protocolRows.isEmpty {
                    Section(L("Protocol vaults")) {
                        ForEach(protocolRows) { row($0) }
                    }
                    .listRowBackground(Color.hlBg)
                }
            }
            Section(header: Text(sectionTitle)) {
                let list = tab == 0 && search.isEmpty ? rows.filter { $0.relationship != "parent" } : rows
                ForEach(list.prefix(200)) { row($0) }
                if store.loading && store.list.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 20)
                } else if list.isEmpty {
                    EmptyState(text: store.error ?? (tab == 1 ? L("No vault deposits yet") : L("Nothing found")), icon: "building.columns")
                } else if list.count > 200 {
                    Text(L("Showing 200 of {0}; refine the search or raise the minimum TVL", list.count))
                        .font(.caption2).foregroundStyle(Color.hlMuted)
                }
            }
            .listRowBackground(Color.hlBg)
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(L("Vaults"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Name, leader or address"))
        .task { await reload(force: false) }
        .refreshable { await reload(force: true) }
    }

    private var sectionTitle: String {
        switch tab {
        case 1: return L("Your vaults")
        case 2: return L("Vaults you lead")
        default: return search.isEmpty ? L("User vaults") : L("Results")
        }
    }

    private func reload(force: Bool) async {
        async let m = model.myVaultEquities()
        async let l = model.leadingVaults()
        await store.loadList(network: model.network, force: force)
        let (mv, lv) = await (m, l)
        mine = mv
        leading = lv
    }

    private func equity(_ v: VaultListItem) -> Double? { mine.first { $0.address == v.address }?.equity }

    private var visible: [VaultListItem] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        var base: [VaultListItem]
        switch tab {
        case 1:
            let addrs = Set(mine.map(\.address))
            base = store.list.filter { addrs.contains($0.address) }
            // Deposits in vaults missing from the stats file still show.
            for e in mine where !base.contains(where: { $0.address == e.address }) {
                base.append(VaultListItem(address: e.address, name: Address.short(e.address), leader: "", tvl: 0, apr: 0,
                                          isClosed: false, relationship: "normal", created: .distantPast, monthPnl: []))
            }
            return base.sorted { (equity($0) ?? 0) > (equity($1) ?? 0) }
        case 2:
            let addrs = Set(leading)
            return store.list.filter { addrs.contains($0.address) }
        default:
            base = store.list.filter { !$0.isClosed && $0.relationship != "child" }
            if q.isEmpty {
                base = base.filter { $0.tvl >= minTvl || $0.relationship == "parent" }
            } else {
                base = base.filter { $0.name.lowercased().contains(q) || $0.address.contains(q) || $0.leader.contains(q) }
            }
        }
        switch sort {
        case 1: return base.sorted { $0.apr > $1.apr }
        case 2: return base.sorted { $0.created > $1.created }
        default: return base.sorted { $0.tvl > $1.tvl }
        }
    }

    private func row(_ v: VaultListItem) -> some View {
        VaultRow(v: v, yours: equity(v))
    }
}

/// A vault in a list; opens its page. Destination-style link: the vault screens are pushed that way from
/// Tools / Portfolio (a value link went through a separate navigation path and Back skipped the list).
struct VaultRow: View {
    let v: VaultListItem
    var yours: Double? = nil

    var body: some View {
        NavigationLink {
            VaultDetailView(address: v.address, name: v.name)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(v.name).font(.subheadline.bold()).lineLimit(1)
                        if v.isClosed { Badge(text: L("Closed"), color: .hlMuted) }
                    }
                    HStack(spacing: 6) {
                        Text("TVL \(Fmt.compactUsd(v.tvl))")
                        if !v.leader.isEmpty { Text("· \(Address.short(v.leader))") }
                    }
                    .font(.caption2.monospaced()).foregroundStyle(Color.hlMuted)
                    if let e = yours {
                        Text(L("Yours: {0}", Fmt.usd(e))).font(.caption2.bold()).foregroundStyle(Color.hlAccent)
                    }
                }
                Spacer(minLength: 6)
                VaultSparkline(values: v.monthPnl).frame(width: 54, height: 24)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.pct(v.apr, 1)).font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.pnl(v.apr))
                    Text("APR").font(.system(size: 9)).foregroundStyle(Color.hlMuted)
                }
                .frame(width: 66, alignment: .trailing)
            }
        }
    }
}

/// Every vault a leader runs (open and closed), from the vault list.
struct LeaderVaultsView: View {
    @Environment(AppModel.self) private var model
    @State private var store = VaultStore.shared
    let leader: String

    var body: some View {
        let open = vaults.filter { !$0.isClosed }
        let closed = vaults.filter(\.isClosed)
        List {
            Section {
                HStack {
                    Stat(title: L("Leader"), value: Address.short(leader))
                    Spacer()
                    Stat(title: L("TVL of open vaults"), value: Fmt.compactUsd(open.reduce(0) { $0 + $1.tvl }), align: .trailing)
                }
                Button {
                    UIPasteboard.general.string = leader
                    model.show(.success, L("Address copied"))
                } label: {
                    Label(L("Copy leader address"), systemImage: "doc.on.doc").font(.caption)
                }
            }
            .listRowBackground(Color.hlCard)
            Section(L("Open ({0})", open.count)) {
                ForEach(open) { VaultRow(v: $0) }
                if open.isEmpty && !store.loading { Text(L("None")).font(.caption).foregroundStyle(Color.hlMuted) }
            }
            .listRowBackground(Color.hlBg)
            if !closed.isEmpty {
                Section(L("Closed ({0})", closed.count)) {
                    ForEach(closed) { VaultRow(v: $0) }
                }
                .listRowBackground(Color.hlBg)
            }
            if store.loading && store.list.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(L("Leader's vaults"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadList(network: model.network) }
    }

    private var vaults: [VaultListItem] {
        store.list.filter { $0.leader == leader && $0.relationship != "child" }.sorted { $0.tvl > $1.tvl }
    }
}

/// Month PnL snapshot line.
struct VaultSparkline: View {
    let values: [Double]
    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
            let span = max(hi - lo, 1e-9)
            var p = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1),
                                 y: size.height * CGFloat(1 - (v - lo) / span))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color((values.last ?? 0) >= (values.first ?? 0) ? .hlGreen : .hlRed), lineWidth: 1.3)
        }
    }
}

/// One vault: stats, the user's deposit with deposit / withdraw, performance chart, description,
/// the vault's positions, open orders, trades and depositors; leader settings for the vault's leader.
struct VaultDetailView: View {
    @Environment(AppModel.self) private var model
    let address: String
    let name: String
    @State private var d: VaultDetails?
    @State private var loadError: String?
    @State private var positions: [Position] = []
    @State private var account = AccountSummary()
    @State private var orders: [OpenOrder] = []
    @State private var fills: [Fill] = []
    @State private var tab = 0
    @State private var graph = 0                 // 0 account value, 1 PnL
    @State private var range = "month"
    @State private var transfer: TransferKind?
    @State private var descExpanded = false

    enum TransferKind: String, Identifiable { case deposit, withdraw; var id: String { rawValue } }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let d {
                    header(d)
                    mine(d)
                    chart(d)
                    if !d.description.isEmpty { about(d) }
                    if d.leader == model.userAddress { leaderSettings(d) }
                    details(d)
                } else if let loadError {
                    EmptyState(text: loadError, icon: "exclamationmark.triangle")
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
        }
        .themedBackground()
        .navigationTitle(d?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
            await VaultStore.shared.loadList(network: model.network)     // for the leader's other vaults
        }
        .refreshable { await load() }
        .sheet(item: $transfer) { k in
            if let d { VaultTransferSheet(vault: d, deposit: k == .deposit) { Task { await load() } } }
        }
    }

    private func load() async {
        do {
            async let det = model.vaultDetails(address)
            async let pos = model.vaultPositions(address)
            async let ord = model.vaultOrders(address)
            async let fl = model.vaultFills(address)
            let v = try await det
            let p = await pos
            d = v
            positions = p.positions
            account = p.summary
            orders = await ord
            fills = await fl
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Sections

    private func header(_ d: VaultDetails) -> some View {
        Card {
            HStack(spacing: 6) {
                Text(d.name).font(.headline).lineLimit(2)
                if d.isProtocol { Badge(text: L("Protocol")) }
                if d.isClosed { Badge(text: L("Closed"), color: .hlMuted) }
                Spacer()
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Stat(title: "TVL", value: Fmt.compactUsd(d.tvl))
                    Stat(title: "APR", value: Fmt.pct(d.apr, 1), color: Color.pnl(d.apr))
                    Stat(title: L("30d return"), value: monthReturn(d).map { Fmt.pct($0, 2) } ?? "—",
                         color: Color.pnl(monthReturn(d) ?? 0))
                }
                GridRow {
                    NavigationLink { LeaderVaultsView(leader: d.leader) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Leader")).font(.caption2).foregroundStyle(Color.hlMuted)
                            HStack(spacing: 2) {
                                Text(Address.short(d.leader)).font(.system(size: 13, weight: .medium, design: .monospaced))
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(Color.hlAccent)
                        }
                    }
                    .buttonStyle(.plain)
                    Stat(title: L("Leader's share"), value: Fmt.pct(d.leaderFraction, 1, signed: false))
                    Stat(title: L("Profit share"), value: Fmt.pct(d.leaderCommission, 0, signed: false))
                }
                GridRow {
                    Stat(title: L("Depositors"), value: d.followers.count >= 100 ? "100+" : "\(d.followers.count)")
                    Stat(title: L("Lock-up"), value: L("{0} d", d.lockupDays))
                    Stat(title: L("Deposits"), value: d.allowDeposits && !d.isClosed ? L("Open") : L("Closed"),
                         color: d.allowDeposits && !d.isClosed ? .hlGreen : .hlMuted)
                }
            }
            Button {
                UIPasteboard.general.string = d.address
                model.show(.success, L("Address copied"))
            } label: {
                Label(Address.short(d.address), systemImage: "doc.on.doc").font(.caption2.monospaced())
            }
            .buttonStyle(.plain).foregroundStyle(Color.hlMuted)
            let others = VaultStore.shared.list.filter { $0.leader == d.leader && $0.relationship != "child" }.count
            NavigationLink { LeaderVaultsView(leader: d.leader) } label: {
                HStack {
                    Label(others > 0 ? L("All vaults by this leader ({0})", others) : L("All vaults by this leader"),
                          systemImage: "person.crop.rectangle.stack")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hlAccent)
            }
            .buttonStyle(.plain)
        }
    }

    /// Return over the past month: PnL change / value at the start of the month.
    private func monthReturn(_ d: VaultDetails) -> Double? {
        guard let h = d.history["month"], let v0 = h.value.first?.1, v0 > 0,
              let p0 = h.pnl.first?.1, let p1 = h.pnl.last?.1 else { return nil }
        return (p1 - p0) / v0
    }

    private func mine(_ d: VaultDetails) -> some View {
        Card {
            Text(L("Your deposit")).font(.subheadline.bold())
            if let me = d.me, me.equity > 0 {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Stat(title: L("Balance"), value: Fmt.usd(me.equity))
                        Stat(title: "PnL", value: Fmt.signedUsd(me.pnl), color: Color.pnl(me.pnl))
                        Stat(title: L("All-time PnL"), value: Fmt.signedUsd(me.allTimePnl), color: Color.pnl(me.allTimePnl))
                    }
                    GridRow {
                        Stat(title: L("Days in vault"), value: "\(me.days)")
                        Stat(title: L("Withdrawable"), value: Fmt.usd(d.maxWithdrawable))
                        if let lock = me.lockupUntil, lock > Date() {
                            Stat(title: L("Locked until"), value: Fmt.dateTime(lock), color: .orange)
                        } else {
                            Stat(title: L("Lock-up"), value: L("none"))
                        }
                    }
                }
            } else {
                Text(L("You have no deposit in this vault.")).font(.caption).foregroundStyle(Color.hlMuted)
            }
            HStack(spacing: 8) {
                Button { transfer = .deposit } label: {
                    Text(L("Deposit")).font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 40)
                        .foregroundStyle(Color.hlOnAccent)
                        .background(Color.hlAccent, in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled(!canDeposit(d))
                .opacity(canDeposit(d) ? 1 : 0.4)
                Button { transfer = .withdraw } label: {
                    Text(L("Withdraw")).font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 40)
                        .foregroundStyle(Color.primary)
                        .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled((d.me?.equity ?? 0) <= 0 || !model.canTrade)
                .opacity((d.me?.equity ?? 0) > 0 && model.canTrade ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            if let why = depositBlockedReason(d) {
                Text(why).font(.caption2).foregroundStyle(Color.hlMuted)
            }
        }
    }

    private func canDeposit(_ d: VaultDetails) -> Bool { depositBlockedReason(d) == nil }

    private func depositBlockedReason(_ d: VaultDetails) -> String? {
        if !model.canTrade { return model.account == nil ? L("Add an account in Settings") : L("Watch-only account") }
        if d.isClosed { return L("The vault is closed.") }
        if d.relationship == "child" { return L("This is an HLP strategy; deposit into HLP itself.") }
        if !d.allowDeposits && d.leader != model.userAddress { return L("The leader has closed the vault to new deposits.") }
        return nil
    }

    private func chart(_ d: VaultDetails) -> some View {
        let h = d.history[range]
        let pts = (graph == 0 ? h?.value : h?.pnl) ?? []
        let first = pts.first?.1 ?? 0, last = pts.last?.1 ?? 0
        return Card {
            HStack {
                Picker("", selection: $graph) {
                    Text(L("Account value")).tag(0)
                    Text("PnL").tag(1)
                }
                .pickerStyle(.segmented).fixedSize()
                Spacer()
                Menu {
                    Picker("", selection: $range) {
                        Text(L("24h")).tag("day")
                        Text(L("7d")).tag("week")
                        Text(L("30d")).tag("month")
                        Text(L("All")).tag("allTime")
                    }
                } label: {
                    HStack(spacing: 3) { Text(rangeTitle); Image(systemName: "chevron.down").font(.caption2) }
                        .font(.caption.bold()).foregroundStyle(Color.hlAccent)
                }
            }
            if pts.count > 1 {
                Chart {
                    ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value(L("Date"), p.0), y: .value("USD", p.1))
                            .foregroundStyle(last >= first ? Color.hlGreen : Color.hlRed)
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: axisFormat)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine()
                        AxisValueLabel {
                            if let x = v.as(Double.self) { Text(Fmt.compactUsd(x)).font(.system(size: 9, design: .monospaced)) }
                        }
                    }
                }
                .frame(height: 140)
                HStack {
                    Stat(title: graph == 0 ? L("Change") : "PnL", value: Fmt.signedUsd(last - first), color: Color.pnl(last - first))
                    Spacer()
                }
            } else {
                Text(L("No history yet")).font(.caption).foregroundStyle(Color.hlMuted)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
    }

    private var axisFormat: Date.FormatStyle {
        range == "day" ? .dateTime.hour().minute() : .dateTime.day().month()
    }

    private var rangeTitle: String {
        switch range {
        case "day": return L("24h")
        case "week": return L("7d")
        case "allTime": return L("All")
        default: return L("30d")
        }
    }

    private func about(_ d: VaultDetails) -> some View {
        Card {
            Text(L("About")).font(.subheadline.bold())
            Text(d.description).font(.caption).foregroundStyle(Color.primary.opacity(0.85))
                .lineLimit(descExpanded ? nil : 4)
            if d.description.count > 200 {
                Button(descExpanded ? L("Less") : L("More")) { descExpanded.toggle() }.font(.caption.bold())
            }
        }
    }

    private func leaderSettings(_ d: VaultDetails) -> some View {
        Card {
            Text(L("Leader settings")).font(.subheadline.bold())
            Toggle(L("Accept new deposits"), isOn: Binding(get: { d.allowDeposits }, set: { v in
                model.perform {
                    try await model.vaultModify(d.address, allowDeposits: v, alwaysCloseOnWithdraw: nil)
                    await load()
                    return L("Saved")
                }
            }))
            Toggle(L("Close positions proportionally on every withdrawal"), isOn: Binding(get: { d.alwaysCloseOnWithdraw }, set: { v in
                model.perform {
                    try await model.vaultModify(d.address, allowDeposits: nil, alwaysCloseOnWithdraw: v)
                    await load()
                    return L("Saved")
                }
            }))
            Text(L("To trade for the vault, add your account in Settings with this vault's address as the sub-account/vault address."))
                .font(.caption2).foregroundStyle(Color.hlMuted)
        }
        .font(.caption)
    }

    private func details(_ d: VaultDetails) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            UnderlineTabs(items: [
                .init(id: 0, title: L("Positions"), count: positions.count),
                .init(id: 1, title: L("Orders"), count: orders.count),
                .init(id: 2, title: L("Trades")),
                .init(id: 3, title: L("Depositors")),
            ], selection: $tab)
            switch tab {
            case 0:
                if account.accountValue > 0 {
                    HStack(spacing: 14) {
                        Stat(title: L("Account value"), value: Fmt.usd(account.accountValue))
                        Stat(title: L("Leverage"), value: Fmt.num(account.leverage, 2) + "x")
                    }
                }
                if positions.isEmpty { EmptyState(text: L("No open positions")) }
                ForEach(positions) { positionRow($0) }
            case 1:
                if orders.isEmpty { EmptyState(text: L("No open orders")) }
                ForEach(orders.prefix(100)) { orderRow($0) }
            case 2:
                if fills.isEmpty { EmptyState(text: L("No trades yet")) }
                ForEach(fills.prefix(100)) { fillRow($0) }
            default:
                if d.followers.isEmpty { EmptyState(text: L("No depositors")) }
                ForEach(d.followers.sorted { $0.equity > $1.equity }) { followerRow($0, d: d) }
                if d.followers.count >= 100 {
                    Text(L("The exchange lists the top 100 depositors.")).font(.caption2).foregroundStyle(Color.hlMuted)
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: Rows (read-only: the vault's account, not the user's)

    private func positionRow(_ p: Position) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(model.displayName(p.coin)).font(.subheadline.bold())
                SideBadge(isLong: p.isLong)
                Badge(text: "\(p.leverage)x \(p.isIsolated ? "Iso" : "Cross")", color: .hlMuted)
                Spacer()
                Text(Fmt.signedUsd(p.unrealizedPnl)).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.pnl(p.unrealizedPnl))
            }
            HStack(spacing: 12) {
                Stat(title: L("Size"), value: Fmt.num(p.size, 4))
                Stat(title: L("Value"), value: Fmt.compactUsd(p.positionValue))
                Stat(title: L("Entry"), value: Fmt.price(p.entryPx))
                Stat(title: L("Liq."), value: p.liquidationPx.map { Fmt.price($0) } ?? "—", color: .orange)
            }
        }
        .padding(10)
        .background(Color.hlCard, in: RoundedRectangle(cornerRadius: 10))
    }

    private func orderRow(_ o: OpenOrder) -> some View {
        HStack(spacing: 8) {
            Text(model.displayName(o.coin)).font(.caption.bold())
            SideBadge(isLong: o.isBuy)
            Text(o.typeTitle).font(.caption2).foregroundStyle(Color.hlMuted)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.price(o.isTrigger ? o.triggerPx : o.limitPx)).font(.system(size: 12, design: .monospaced))
                Text(Fmt.num(o.sz, 4)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.hlMuted)
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
        .background(Color.hlCard, in: RoundedRectangle(cornerRadius: 8))
    }

    private func fillRow(_ f: Fill) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(model.displayName(f.coin)).font(.caption.bold())
                    Text(f.dirTitle).font(.caption2).foregroundStyle(f.isBuy ? Color.hlGreen : Color.hlRed)
                }
                Text(Fmt.dateTime(f.time)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.hlMuted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(Fmt.num(f.sz, 4)) @ \(Fmt.price(f.px))").font(.system(size: 11, design: .monospaced))
                if f.closedPnl != 0 {
                    Text(Fmt.signedUsd(f.closedPnl)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.pnl(f.closedPnl))
                }
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
        .background(Color.hlCard, in: RoundedRectangle(cornerRadius: 8))
    }

    private func followerRow(_ f: VaultFollower, d: VaultDetails) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(Address.short(f.user)).font(.caption.monospaced())
                    if f.user == d.leader { Badge(text: L("Leader")) }
                    if f.user == model.userAddress { Badge(text: L("You"), color: .hlGreen) }
                }
                Text(L("{0} d", f.days)).font(.system(size: 9)).foregroundStyle(Color.hlMuted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.usd(f.equity)).font(.system(size: 12, design: .monospaced))
                Text(Fmt.signedUsd(f.allTimePnl)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.pnl(f.allTimePnl))
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
        .background(Color.hlCard, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Deposit into / withdraw from a vault.
struct VaultTransferSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vault: VaultDetails
    let deposit: Bool
    var onDone: () -> Void = {}
    @State private var amountText = ""
    @State private var busy = false

    var body: some View {
        let available = deposit ? model.vaultDepositAvailable : vault.maxWithdrawable
        let amount = Fmt.parse(amountText) ?? 0
        let locked = !deposit && (vault.me?.lockupUntil.map { $0 > Date() } ?? false)
        NavigationStack {
            Form {
                Section {
                    NumField(title: "USDC", text: $amountText) {
                        Button("MAX") { amountText = Fmt.input((available * 100).rounded(.down) / 100, 2) }
                            .font(.caption.bold())
                    }
                    LabeledContent(deposit ? L("Available to deposit") : L("Available to withdraw"), value: Fmt.usd(available))
                    if !deposit, let me = vault.me {
                        LabeledContent(L("Your balance in the vault"), value: Fmt.usd(me.equity))
                    }
                } footer: {
                    Text(notes).font(.caption2)
                }
                if locked, let until = vault.me?.lockupUntil {
                    Section {
                        Label(L("Your deposit is locked until {0}", Fmt.dateTime(until)), systemImage: "lock")
                            .font(.caption).foregroundStyle(Color.orange)
                    }
                }
                if amount > available + 0.000_001 {
                    Section {
                        Text(L("More than available")).font(.caption).foregroundStyle(Color.hlRed)
                    }
                }
                Section {
                    PrimaryButton(title: deposit ? L("Deposit") : L("Withdraw"), busy: busy,
                                  disabled: amount <= 0 || amount > available + 0.000_001 || locked || !model.canTrade) {
                        busy = true
                        Task {
                            do {
                                try await model.vaultTransfer(vault.address, deposit: deposit, usd: amount)
                                model.show(.success, deposit ? L("Deposited {0} to {1}", Fmt.usd(amount), vault.name)
                                                             : L("Withdrew {0} from {1}", Fmt.usd(amount), vault.name))
                                onDone()
                                dismiss()
                            } catch { model.show(.error, error.localizedDescription) }
                            busy = false
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(deposit ? L("Deposit to {0}", vault.name) : L("Withdraw from {0}", vault.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } } }
            .keyboardDoneToolbar()
        }
        .presentationDetents([.medium, .large])
    }

    private var notes: String {
        if deposit {
            var s = L("Deposits are locked for {0} d: they can be withdrawn after that.", vault.lockupDays)
            if vault.leaderCommission > 0 {
                s += " " + L("The leader takes {0} of the profit on your deposit.", Fmt.pct(vault.leaderCommission, 0, signed: false))
            }
            return s
        }
        var s = L("The amount available depends on the vault's open positions and margin.")
        if vault.alwaysCloseOnWithdraw {
            s += " " + L("This vault closes positions proportionally on every withdrawal.")
        }
        return s
    }
}
