import SwiftUI
import Charts

/// Account value / PnL history. Touch and slide to read a point.
struct EquityChart: View {
    let points: [(Date, Double)]
    let isPnl: Bool
    let intraday: Bool
    /// Full screen: more labels.
    var detailed = false
    @Binding var selection: Date?

    /// The history point closest to a time.
    static func nearest(_ points: [(Date, Double)], _ date: Date?) -> (Date, Double)? {
        guard let date else { return nil }
        return points.min { abs($0.0.timeIntervalSince(date)) < abs($1.0.timeIntervalSince(date)) }
    }

    var body: some View {
        let values = points.map(\.1)
        let color: Color = (values.last ?? 0) >= (values.first ?? 0) ? .hlGreen : .hlRed
        // PnL is read against zero, the account value against its own range.
        let least = values.min() ?? 0, most = values.max() ?? 1
        let lo = isPnl ? min(least, 0) : least, hi = isPnl ? max(most, 0) : most
        let pad = max((hi - lo) * 0.08, abs(hi) * 0.001, 0.01)
        let bottom = lo - pad, top = hi + pad
        let base: Double = isPnl ? 0 : bottom
        let picked = Self.nearest(points, selection)
        let dates: Date.FormatStyle = intraday ? .dateTime.hour().minute() : .dateTime.day().month()
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Time", p.0), yStart: .value("Base", base), yEnd: .value("USD", p.1))
                    .foregroundStyle(color.opacity(0.16))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Time", p.0), y: .value("USD", p.1))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if isPnl {
                RuleMark(y: .value("Zero", 0.0))
                    .foregroundStyle(Color.hlMuted.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let picked {
                RuleMark(x: .value("Time", picked.0))
                    .foregroundStyle(Color.hlMuted.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Time", picked.0), y: .value("USD", picked.1))
                    .foregroundStyle(color)
                    .symbolSize(60)
            } else if let last = points.last {
                PointMark(x: .value("Time", last.0), y: .value("USD", last.1))
                    .foregroundStyle(color)
                    .symbolSize(36)
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: bottom...top)
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: detailed ? 6 : 4)) { _ in
                if detailed { AxisGridLine().foregroundStyle(Color.hlMuted.opacity(0.12)) }
                AxisValueLabel(format: dates, collisionResolution: .greedy)
                    .font(.system(size: 11))
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: detailed ? 6 : 4)) { v in
                AxisGridLine().foregroundStyle(Color.hlMuted.opacity(0.15))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(Fmt.axisUsd(d)).font(.system(size: 11, design: .monospaced)) }
                }
            }
        }
    }
}

/// The number above the chart: the latest value, or the one under the finger with its time.
struct EquityReadout: View {
    let points: [(Date, Double)]
    let isPnl: Bool
    let rangeTitle: String
    let selection: Date?
    var size: CGFloat = 22

    var body: some View {
        let picked = EquityChart.nearest(points, selection)
        let v = picked?.1 ?? points.last?.1 ?? 0
        // The PnL of the range starts from its first point.
        let shown = isPnl ? v - (points.first?.1 ?? 0) : v
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(isPnl ? Fmt.signedUsd(shown) : Fmt.usd(shown))
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(isPnl ? Color.pnl(shown) : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(picked.map { Fmt.dateTime($0.0) } ?? rangeTitle)
                .font(.caption).foregroundStyle(Color.hlMuted).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// PnL, volume, fees and funding of a range in one row.
struct RangeTotals: View {
    @Environment(AppModel.self) private var model
    let rangeId: String

    var body: some View {
        if let r = model.portfolioRanges[rangeId] {
            let s = model.rangeStats(since: model.rangeStart(rangeId))
            HStack(alignment: .top, spacing: 8) {
                cell(L("PnL"), Fmt.signedUsd(r.pnlChange), Color.pnl(r.pnlChange))
                cell(L("Volume"), Fmt.compactUsd(r.volume))
                cell(L("Fees"), s.map { Fmt.signedUsd(-$0.fees) } ?? "…")
                cell(L("Funding"), s.map { Fmt.signedUsd($0.funding) } ?? "…", s.map { Color.pnl($0.funding) } ?? .primary)
            }
        }
    }

    private func cell(_ title: String, _ value: String, _ color: Color = .primary) -> some View {
        Stat(title: title, value: value, color: color).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The chart on the whole screen; turning the phone gives it the long side.
struct EquityChartScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @Binding var range: PortfolioView.ChartRange
    @Binding var graph: PortfolioView.Graph
    @State private var selection: Date?

    var body: some View {
        let landscape = vSize == .compact
        let r = model.portfolioRanges[range.rawValue]
        let pts: [(Date, Double)] = (graph == .value ? r?.accountValue : r?.pnl) ?? []
        NavigationStack {
            VStack(spacing: landscape ? 6 : 12) {
                if landscape {
                    HStack(spacing: 12) {
                        CloseIconButton { close() }
                        EquityReadout(points: pts, isPnl: graph == .pnl, rangeTitle: range.title, selection: selection, size: 20)
                        graphPicker.fixedSize()
                        rangePicker.frame(width: 220)
                    }
                    .padding(.top, 8)
                } else {
                    graphPicker
                    rangePicker
                    EquityReadout(points: pts, isPnl: graph == .pnl, rangeTitle: range.title, selection: selection, size: 30)
                }
                if pts.count > 1 {
                    EquityChart(points: pts, isPnl: graph == .pnl, intraday: range == .day, detailed: true, selection: $selection)
                        .frame(maxHeight: .infinity)
                } else {
                    Text(L("No history yet")).font(.caption).foregroundStyle(Color.hlMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                RangeTotals(rangeId: range.rawValue)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, landscape ? 4 : 14)
            .themedBackground()
            .navigationTitle(model.account?.name ?? L("Portfolio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(landscape ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Close")) { close() }
                }
            }
            .onChange(of: range) { selection = nil }
            .onChange(of: graph) { selection = nil }
            .onAppear { OrientationLock.allow(.allButUpsideDown) }
            .onDisappear { OrientationLock.allow(.portrait, rotateTo: .portrait) }
            .task(id: range) { _ = await model.loadLongHistory(since: model.rangeStart(range.rawValue)) }
        }
    }

    private func close() {
        OrientationLock.allow(.portrait, rotateTo: .portrait)
        dismiss()
    }

    private var graphPicker: some View {
        Picker("", selection: $graph) { ForEach(PortfolioView.Graph.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented)
    }

    private var rangePicker: some View {
        Picker("", selection: $range) { ForEach(PortfolioView.ChartRange.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented)
    }
}
