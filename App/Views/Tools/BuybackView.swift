import SwiftUI
import Charts
import HyperCore

/// The Assistance Fund's HYPE purchases and the payouts that feed them.
struct BuybackView: View {
    @Environment(AppModel.self) private var model
    @State private var loading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !model.network.isMainnet {
                    EmptyState(text: L("The buyback runs on the main network only"), icon: "cart")
                } else if let b = model.buyback {
                    if let f = model.buybackFund { now(b, f) }
                    TimelineView(.periodic(from: .now, by: 60)) { t in
                        if let n = b.expected(now: t.date.timeIntervalSince1970 * 1000).first { next(n, now: t.date) }
                    }
                    past(b, model.buybackFund)
                    options
                    Text(Self.about)
                        .font(.caption).foregroundStyle(Color.hlMuted).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if loading {
                    ProgressView().padding(.top, 60)
                } else {
                    EmptyState(text: L("Could not load the buyback. Pull down to try again."), icon: "exclamationmark.triangle")
                }
            }
            .padding(12)
        }
        .themedBackground()
        .screenBar(L("HYPE buyback"))
        .refreshable { await load() }
        .task { await load() }
    }

    private static var about: String {
        L("The exchange earns interest on its USDC reserves. Thirty days of it make a payout: 7 days later, at 00:00 UTC, the sum goes to the Assistance Fund, which spends it on HYPE. The fund also buys with the trading fees every day.")
    }

    private func load() async {
        loading = true
        async let a = model.loadBuyback()
        async let b: Void = model.loadBuybackFund()
        _ = await (a, b)
        loading = false
    }

    // MARK: Now

    private func now(_ b: Buyback, _ f: BuybackFund) -> some View {
        let usual = b.usualDay(f.days.dropLast().map { (time: $0.time, usd: $0.usd) }) ?? 0
        let price = model.market("HYPE")?.markPx ?? 0
        let since = b.payouts.last.flatMap { f.price(at: $0) }.map { price > 0 && $0 > 0 ? price / $0 - 1 : 0 }
        return Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Bought in 24 hours")).font(.caption).foregroundStyle(Color.hlMuted)
                    Text(Fmt.compactUsd(f.last24h)).font(.system(size: 26, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                if usual > 0, f.last24h > usual * 1.5 {
                    Badge(text: L("{0}× the usual", Fmt.num(f.last24h / usual, 1)), color: .hlGreen)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                Stat(title: L("Usual day"), value: usual > 0 ? Fmt.compactUsd(usual) : "—").column()
                Stat(title: L("Not spent yet"), value: Fmt.compactUsd(f.usdc)).column()
                Stat(title: L("HYPE since the payout"), value: since.map { Fmt.pct($0, 1) } ?? "—", color: Color.pnl(since ?? 0)).column()
            }
            if f.days.count > 1 { days(f.days, b) }
            if f.hype > 0 {
                Text(L("The fund holds {0} HYPE (≈ {1}), bought at {2} on average.", Fmt.compact(f.hype), Fmt.compactUsd(f.hype * price),
                       Fmt.price(f.cost / f.hype, decimals: 2)))
                    .font(.caption2).foregroundStyle(Color.hlMuted)
            }
        }
    }

    /// Purchases by day (UTC); the days of a payout stand out.
    private func days(_ days: [BuybackFund.Day], _ b: Buyback) -> some View {
        Chart(days) { d in
            let paid = b.payouts.contains { $0.time >= d.time - 1000 && $0.time < d.time + Buyback.day }
            BarMark(x: .value("Day", Self.dayLabel(d.time)), y: .value("USD", d.usd), width: .ratio(0.7))
                .foregroundStyle(paid ? Color.hlAccent : Color.hlAccent.opacity(0.35))
                .cornerRadius(2)
        }
        .chartXAxis {
            AxisMarks(values: days.enumerated().filter { ($0.offset - days.count + 1) % 4 == 0 }.map { Self.dayLabel($0.element.time) }) { v in
                AxisValueLabel {
                    if let day = v.as(String.self) { Text(day).font(.system(size: 9)).foregroundStyle(Color.hlMuted) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine().foregroundStyle(Color.hlMuted.opacity(0.15))
                AxisValueLabel {
                    if let usd = v.as(Double.self) { Text(Fmt.axisUsd(usd)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.hlMuted) }
                }
            }
        }
        .frame(height: 110)
        .accessibilityLabel(L("Purchases by day"))
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    private static func dayLabel(_ ms: Double) -> String { dayFormatter.string(from: Date(timeIntervalSince1970: ms / 1000)) }

    // MARK: Next

    private func next(_ n: Buyback.Expected, now: Date) -> some View {
        let time = Date(timeIntervalSince1970: n.time / 1000)
        return Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Next payout")).font(.caption).foregroundStyle(Color.hlMuted)
                    Text("≈ " + Fmt.compactUsd(n.amount)).font(.system(size: 20, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.dateTime(time)).font(.caption).foregroundStyle(Color.hlMuted)
                    Text(Self.left(time.timeIntervalSince(now))).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Color.hlOrange)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(n.daysCounted), total: Double(Buyback.intervalDays)).tint(Color.hlAccent)
                Text(n.daysCounted < Buyback.intervalDays
                     ? L("Collected {0} in {1} days of {2}", Fmt.compactUsd(n.accrued), n.daysCounted, Buyback.intervalDays)
                     : L("All {0} days are counted, the sum is final", Buyback.intervalDays))
                    .font(.caption2).foregroundStyle(Color.hlMuted)
            }
            if n.isLate {
                Text(L("It is late: payouts come only at 00:00 UTC, so this is the next possible time.")).font(.caption2).foregroundStyle(Color.hlOrange)
            }
            if n.isFunded {
                Label(L("The money is already at the payout address"), systemImage: "checkmark.circle").font(.caption2).foregroundStyle(Color.hlGreen)
            }
        }
    }

    /// "29 d 10 h", on the last day "10 h 5 min".
    private static func left(_ seconds: TimeInterval) -> String {
        let m = Int(max(0, seconds) / 60)
        return m >= 1440 ? L("{0} d {1} h", m / 1440, m / 60 % 24) : L("{0} h {1} min", m / 60, m % 60)
    }

    // MARK: Past

    private func past(_ b: Buyback, _ f: BuybackFund?) -> some View {
        Card {
            Text(L("Payouts")).font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(L("Date")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("Amount"))
                    Text(L("HYPE, 1 day"))
                    Text(L("7 days"))
                }
                .font(.caption2).foregroundStyle(Color.hlMuted)
                ForEach(b.payouts.suffix(12).reversed()) { p in
                    GridRow {
                        Text(Fmt.dateTime(Date(timeIntervalSince1970: p.time / 1000))).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Fmt.compactUsd(p.amount))
                        change(f?.change(after: p, days: 1))
                        change(f?.change(after: p, days: 7))
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Text(L("The dates are known to everyone in advance, and the payouts are few: take this as background, not as a signal to trade."))
                .font(.caption2).foregroundStyle(Color.hlMuted)
        }
    }

    private func change(_ v: Double?) -> some View {
        Text(v.map { Fmt.pct($0, 1) } ?? "—").foregroundStyle(v.map { Color.pnl($0) } ?? Color.hlMuted)
    }

    // MARK: Options

    private var options: some View {
        @Bindable var model = model
        return RowCard {
            ToggleRow(title: L("Payouts on the HYPE chart"), isOn: $model.chartLineSettings.buybacks)
            HStack {
                Text(L("Reminder")).font(.subheadline.weight(.medium))
                Spacer()
                Menu {
                    ForEach(BuybackReminder.allCases) { r in
                        Button { Task { await model.setBuybackReminder(r) } } label: {
                            if r == model.buybackReminder { Label(title(r), systemImage: "checkmark") } else { Text(title(r)) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(title(model.buybackReminder)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.subheadline).foregroundStyle(Color.hlAccent)
                }
                .accessibilityIdentifier("buyback-reminder")
            }
            Button { model.select("HYPE") } label: {
                Text(L("Open the HYPE chart")).font(.subheadline.weight(.medium)).foregroundStyle(Color.hlAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// With the phone's time of the next payout.
    private func title(_ r: BuybackReminder) -> String {
        guard r != .off else { return L("Off") }
        let payout = model.buyback?.expected(now: Date().timeIntervalSince1970 * 1000).first.map { Date(timeIntervalSince1970: $0.time / 1000) }
        let time = payout.flatMap { r.date(for: $0) }.map { " · " + String(Fmt.time($0).prefix(5)) } ?? ""
        switch r {
        case .off: return L("Off")
        case .evening: return L("Evening before") + time
        case .payout: return L("At the payout") + time
        case .morning: return L("Morning after") + time
        }
    }
}
