import SwiftUI

struct MarketsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barLift) private var lift
    @State private var segment: Segment = .perps
    @State private var search = ""
    @State private var sort: SortKey = .volume
    @State private var descending = true
    @State private var category: String?

    enum Segment: String, CaseIterable, Identifiable {
        case favorites = "★", perps = "Perps", hip3 = "HIP-3", spot = "Spot", outcomes = "Outcomes"
        var id: String { rawValue }
    }

    enum SortKey: String, CaseIterable, Identifiable {
        case volume = "24h Volume", change = "Change", funding = "Funding", oi = "Open Interest", name = "Name", price = "Price"
        var id: String { rawValue }
    }

    var body: some View {
        let landscape = model.landscape
        NavigationStack {
            VStack(spacing: 0) {
                if landscape {
                    // One row instead of the navigation bar, the search bar and the segments.
                    HStack(spacing: 12) {
                        ConnectionDot(connected: model.wsConnected)
                        SearchField(text: $search, prompt: L("Search coin")).frame(width: 220)
                        segments
                        moversLink
                        sortMenu
                    }
                    .font(.system(size: 17))
                    .foregroundStyle(Color.hlAccent)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                } else {
                    // The tab bar names the screen: no title, and the search shares its row with the buttons.
                    HStack(spacing: 10) {
                        ConnectionDot(connected: model.wsConnected)
                        // Only flag the test network; on mainnet the connection dot is enough.
                        if !model.network.isMainnet {
                            Text(model.network.title).font(.caption).foregroundStyle(Color.hlOrange)
                                .lineLimit(1).fixedSize()
                        }
                        SearchField(text: $search, prompt: L("Search coin"), height: BarIcon.size)
                        HStack(spacing: 2) {
                            moversLink
                            sortMenu
                        }
                    }
                    .font(.system(size: 17))
                    .foregroundStyle(Color.hlAccent)
                    .padding(.leading, 16)
                    .padding(.trailing, 10)
                    .padding(.top, -lift)
                    .padding(.bottom, 8)
                    segments
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }

                if segment == .hip3 && search.isEmpty && !availableCategories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryChip(nil, L("All"))
                            ForEach(availableCategories) { c in categoryChip(c.rawValue, c.title) }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.bottom, 6)
                }

                if segment == .outcomes {
                    OutcomesList(search: search)
                } else {
                    MarketList(markets: list, wide: landscape, onSelect: { model.select($0.id) })
                }
            }
            .themedBackground()
            .navigationTitle(L("Markets"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .background { SwipeBack().frame(width: 0, height: 0) }
            .refreshable { await model.refreshMarkets(allHip3: true) }
            .overlay {
                if !model.metaLoaded { ProgressView(L("Loading markets…")) }
            }
        }
    }

    private var segments: some View {
        Picker("", selection: $segment) {
            ForEach(Segment.allCases) { Text(L($0.rawValue)).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private var moversLink: some View {
        NavigationLink { MoversView() } label: {
            Image(systemName: "flame").frame(width: 34, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel(L("Movers"))
    }

    private var sortMenu: some View {
        Menu {
            Picker(L("Sort"), selection: $sort) {
                ForEach(SortKey.allCases) { Text(L($0.rawValue)).tag($0) }
            }
            Toggle(L("Descending"), isOn: $descending)
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle").frame(width: 34, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel(L("Sort"))
    }

    private var availableCategories: [MarketCategory] {
        let present = Set(model.hip3.compactMap { model.categories[$0.id] })
        return MarketCategory.allCases.filter { present.contains($0.rawValue) }
    }

    private func categoryChip(_ value: String?, _ title: String) -> some View {
        Button { category = value } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(category == value ? Color.hlAccent.opacity(0.2) : Color.hlCard, in: Capsule())
                .foregroundStyle(category == value ? Color.hlAccent : .primary)
        }
        .buttonStyle(.plain)
    }

    private var list: [Market] {
        var base: [Market]
        let q = search.trimmingCharacters(in: .whitespaces).uppercased()
        if !q.isEmpty {
            // Search across all markets regardless of the selected segment.
            let all: [Market] = model.perps + model.hip3 + model.spots
            base = all.map { model.marketById[$0.id] ?? $0 }.filter { $0.name.uppercased().contains(q) || $0.id.uppercased().contains(q) }
        } else {
            switch segment {
            case .perps: base = model.perps.map { model.marketById[$0.id] ?? $0 }
            case .hip3:
                base = model.hip3.map { model.marketById[$0.id] ?? $0 }
                if let category { base = base.filter { model.categories[$0.id] == category } }
            case .spot: base = model.spots.map { model.marketById[$0.id] ?? $0 }.filter { $0.dayNtlVlm > 0 }
            case .favorites: base = model.favorites.compactMap { model.marketById[$0] }
            case .outcomes: base = []
            }
        }
        let sorted: [Market]
        switch sort {
        case .volume: sorted = base.sorted { $0.dayNtlVlm < $1.dayNtlVlm }
        case .change: sorted = base.map { ($0, model.change24h($0)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        case .funding: sorted = base.sorted { $0.funding < $1.funding }
        case .oi: sorted = base.sorted { $0.openInterestUsd < $1.openInterestUsd }
        case .name: sorted = base.sorted { $0.name > $1.name }
        case .price: sorted = base.sorted { $0.markPx < $1.markPx }
        }
        let ordered = descending ? Array(sorted.reversed()) : sorted
        // Favorites first, each group keeping the chosen sort order.
        return ordered.filter { model.favorites.contains($0.id) } + ordered.filter { !model.favorites.contains($0.id) }
    }
}

/// Search field that shares a row with other controls; the system one takes a row of its own.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var height: CGFloat = 32

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Color.hlMuted)
            TextField(prompt, text: $text)
                .font(.system(size: 15))
                .foregroundStyle(Color.primary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.hlMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Clear"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(Color.hlCard2, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MarketList: View {
    @Environment(AppModel.self) private var model
    let markets: [Market]
    /// Landscape: volume, open interest and funding in their own columns.
    var wide = false
    let onSelect: (Market) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Above the list: the names stay while it scrolls.
            HStack(spacing: 8) {
                Text(wide ? L("Coin") : L("Coin / Volume")).frame(maxWidth: .infinity, alignment: .leading)
                if wide {
                    Text(L("24h volume")).frame(width: MarketRow.column, alignment: .trailing)
                    Text(L("Open interest")).frame(width: MarketRow.column, alignment: .trailing)
                    Text(L("Funding")).frame(width: MarketRow.column, alignment: .trailing)
                }
                Text(L("Price")).frame(width: 100, alignment: .trailing)
                Text(L("24h")).frame(width: 76, alignment: .trailing)
            }
            .font(.caption2)
            .foregroundStyle(Color.hlMuted)
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
            Rectangle().fill(Color.hlMuted.opacity(0.25)).frame(height: 0.5)
            rows
        }
    }

    private var rows: some View {
        List {
            ForEach(markets) { m in
                MarketRow(market: m, wide: wide)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(m) }
                    .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16))
                    .listRowBackground(Color.hlBg)
                    .swipeActions(edge: .leading) {
                        Button { model.toggleFavorite(m.id) } label: {
                            Image(systemName: model.favorites.contains(m.id) ? "star.slash" : "star")
                        }
                        .tint(Color.hlYellow)
                    }
            }
            if markets.isEmpty && model.metaLoaded {
                EmptyState(text: L("Nothing found"), icon: "magnifyingglass").listRowBackground(Color.hlBg)
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, wide ? 38 : 42)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }
}

struct MarketRow: View {
    static let column: CGFloat = 104
    @Environment(AppModel.self) private var model
    let market: Market
    var wide = false

    var body: some View {
        let px = model.mid(market.id)
        let change = market.prevDayPx > 0 && px > 0 ? px / market.prevDayPx - 1 : market.change24h
        HStack(spacing: 8) {
            Button { model.toggleFavorite(market.id) } label: {
                Image(systemName: model.favorites.contains(market.id) ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(model.favorites.contains(market.id) ? Color.hlYellow : Color.hlMuted)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(market.name).font(.system(size: 15, weight: .semibold))
                    if !market.isSpot { Badge(text: "\(market.maxLeverage)x") }
                    if market.isHip3 { Badge(text: market.dex, color: Color.hlOrange) }
                }
                if !wide {
                    HStack(spacing: 6) {
                        Text(Fmt.compactUsd(market.dayNtlVlm)).font(.caption2).foregroundStyle(Color.hlMuted)
                        if !market.isSpot {
                            Text("F " + Fmt.pct(market.funding, 4)).font(.caption2).foregroundStyle(fundingColor)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                Group {
                    Text(Fmt.compactUsd(market.dayNtlVlm)).frame(width: Self.column, alignment: .trailing)
                    Text(market.isSpot ? "—" : Fmt.compactUsd(market.openInterestUsd)).frame(width: Self.column, alignment: .trailing)
                    Text(market.isSpot ? "—" : Fmt.pct(market.funding, 4))
                        .foregroundStyle(market.isSpot ? Color.hlMuted : fundingColor)
                        .frame(width: Self.column, alignment: .trailing)
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.hlMuted)
                .lineLimit(1)
            }
            Text(Fmt.price(px))
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 100, alignment: .trailing)
            ChangePill(value: change).frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    private var fundingColor: Color {
        (market.funding >= 0 ? Color.hlGreen : Color.hlRed).opacity(0.8)
    }
}

/// Markets as tiles in three columns: the picker in landscape, where a list shows two rows over the keyboard.
struct MarketTiles: View {
    @Environment(AppModel.self) private var model
    let markets: [Market]
    let onSelect: (Market) -> Void
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(markets) { m in
                    Button { onSelect(m) } label: { tile(m) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 12)
            if markets.isEmpty && model.metaLoaded { EmptyState(text: L("Nothing found"), icon: "magnifyingglass") }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func tile(_ m: Market) -> some View {
        let px = model.mid(m.id)
        let change = m.prevDayPx > 0 && px > 0 ? px / m.prevDayPx - 1 : m.change24h
        return HStack(spacing: 6) {
            if model.favorites.contains(m.id) {
                Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color.hlYellow)
            }
            Text(m.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
            if m.isHip3 { Badge(text: m.dex, color: Color.hlOrange) }
            Spacer(minLength: 4)
            Text(Fmt.price(px)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.primary)
            Text(Fmt.pct(change)).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Color.pnl(change))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(Color.hlCard, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if m.id == model.selectedCoin { RoundedRectangle(cornerRadius: 8).stroke(Color.hlAccent.opacity(0.7), lineWidth: 1) }
        }
        .contentShape(Rectangle())
    }
}

/// Sheet for picking the active market from the trade screen.
struct MarketPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @AppStorage("marketPickerKind") private var kind = 0   // 3 favorites, 0 perps, 1 HIP-3, 2 spot
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        let landscape = vSize == .compact
        NavigationStack {
            VStack(spacing: 0) {
                if landscape {
                    HStack(spacing: 12) {
                        CloseIconButton { dismiss() }
                        SearchField(text: $search, prompt: L("Search coin"))
                        kindPicker
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    MarketTiles(markets: list, onSelect: pick)
                } else {
                    HStack(spacing: 10) {
                        CloseIconButton(height: BarIcon.size) { dismiss() }
                        SearchField(text: $search, prompt: L("Search coin"), height: BarIcon.size)
                    }
                    .padding(.horizontal)
                    // Clear of the sheet's round corners.
                    .padding(.top, 16).padding(.bottom, 8)
                    kindPicker.padding(.horizontal).padding(.bottom, 6)
                    MarketList(markets: list, onSelect: pick)
                }
            }
            .themedBackground()
            .navigationTitle(L("Select market"))
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var kindPicker: some View {
        Picker("", selection: $kind) {
            Text("★").tag(3)
            Text(L("Perps")).tag(0)
            Text("HIP-3").tag(1)
            Text(L("Spot")).tag(2)
        }
        .pickerStyle(.segmented)
    }

    private func pick(_ m: Market) {
        model.select(m.id, openTrade: false)
        dismiss()
    }

    var list: [Market] {
        let q = search.uppercased()
        let all: [Market] = model.perps + model.hip3 + model.spots
        let source: [Market]
        if !q.isEmpty { source = all }
        else if kind == 3 { source = model.favorites.compactMap { model.marketById[$0] } }
        else { source = [model.perps, model.hip3, model.spots][min(max(kind, 0), 2)] }
        let base: [Market] = source.map { model.marketById[$0.id] ?? $0 }
        let filtered: [Market] = q.isEmpty ? base.filter { kind != 2 || $0.dayNtlVlm > 0 } : base.filter { $0.name.uppercased().contains(q) || $0.id.uppercased().contains(q) }
        let favs = filtered.filter { model.favorites.contains($0.id) }.sorted { $0.dayNtlVlm > $1.dayNtlVlm }
        let rest = filtered.filter { !model.favorites.contains($0.id) }.sorted { $0.dayNtlVlm > $1.dayNtlVlm }
        return favs + rest
    }
}
