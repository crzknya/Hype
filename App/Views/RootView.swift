import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vSize
    @State private var insets = EdgeInsets()
    @State private var turning: Task<Void, Never>?
    /// The phone turned under an open sheet: the old layout is still there, squeezed into the new shape.
    @State private var turnPending = false

    var body: some View {
        let landscape = model.landscape
        let rebuildId = "\(model.language.rawValue)-\(model.theme.rawValue)"
        ZStack(alignment: .top) {
            tabs(barHidden: landscape)
                // Phones without a cut-out have no side inset for the rail.
                .padding(.leading, landscape ? max(0, 52 - insets.leading) : 0)
                // The landscape screens make room for the keyboard themselves; moving their container too
                // pushed them off the top.
                .ignoresSafeArea(.keyboard, edges: landscape ? .all : [])
                .tint(.hlAccent)
                // The cut-out ends about 11 pt above the safe area; phones without one have the clock there.
                .environment(\.barLift, insets.top > 40 ? 10 : 0)
                .id(rebuildId)

            if landscape {
                // The tab bar would take a fifth of the height: a rail beside the camera cut-out instead.
                LandscapeRail(selection: tabSelection)
                    .frame(width: max(insets.leading, 52))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ignoresSafeArea(.container, edges: .leading)
                    .ignoresSafeArea(.keyboard)
                    .id(rebuildId)
            }

            if turnPending { Color.hlBg.ignoresSafeArea() }

            if model.perfOverlay {
                PerfOverlay()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 8)
                    .padding(.top, 48)
                    .allowsHitTesting(false)
                    .zIndex(15)
            }

            if model.locked {
                LockView().zIndex(20)
            }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
        .themedBackground()
        .onChange(of: vSize, initial: true) { _, size in followTurn(size == .compact) }
        // Toasts are drawn in a window above sheets (see ToastWindow).
        .onAppear { ToastWindow.install(model) }
    }

    /// Switches the layout after the phone turned. An open sheet belongs to a row or a form of the current
    /// layout and would close with it, so the switch waits until nothing is open.
    private func followTurn(_ landscape: Bool) {
        turning?.cancel()
        turnPending = false
        guard landscape != model.landscape else { return }
        guard PhoneTurn.somethingPresented else { model.landscape = landscape; return }
        turnPending = true
        turning = Task {
            while PhoneTurn.somethingPresented {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            model.landscape = landscape
            turnPending = false
        }
    }

    /// Tapping the open Trade tab again toggles Chart ⇄ Order (the binding is set on every tap).
    private var tabSelection: Binding<AppTab> {
        Binding(get: { model.tab }, set: { new in
            if new == model.tab && new == .trade { model.tradeTabReselected += 1 }
            model.tab = new
        })
    }

    private func tabs(barHidden: Bool) -> some View {
        let bar: Visibility = barHidden ? .hidden : .automatic
        return TabView(selection: tabSelection) {
            MarketsView()
                .toolbar(bar, for: .tabBar)
                .tabItem { Label(AppTab.markets.title, systemImage: AppTab.markets.icon) }
                .tag(AppTab.markets)
            TradeView()
                .toolbar(bar, for: .tabBar)
                .tabItem { Label(AppTab.trade.title, systemImage: AppTab.trade.icon) }
                .tag(AppTab.trade)
            PortfolioView()
                .toolbar(bar, for: .tabBar)
                .tabItem { Label(AppTab.portfolio.title, systemImage: AppTab.portfolio.icon) }
                .tag(AppTab.portfolio)
            ToolsView()
                .toolbar(bar, for: .tabBar)
                .tabItem { Label(AppTab.tools.title, systemImage: AppTab.tools.icon) }
                .tag(AppTab.tools)
            SettingsView()
                .toolbar(bar, for: .tabBar)
                .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.icon) }
                .tag(AppTab.settings)
        }
    }
}

extension AppTab {
    var title: String {
        switch self {
        case .markets: return L("Markets")
        case .trade: return L("Trade")
        case .portfolio: return L("Portfolio")
        case .tools: return L("Tools")
        case .settings: return L("Settings")
        }
    }
    var icon: String {
        switch self {
        case .markets: return "chart.bar.xaxis"
        case .trade: return "arrow.left.arrow.right"
        case .portfolio: return "briefcase"
        case .tools: return "wrench.and.screwdriver"
        case .settings: return "gearshape"
        }
    }
}

/// The app's tabs in landscape: a column in the side inset, split around the camera cut-out in its middle.
struct LandscapeRail: View {
    @Binding var selection: AppTab

    var body: some View {
        VStack(spacing: 0) {
            item(.markets)
            item(.trade)
            item(.portfolio)
            Spacer(minLength: 0)
            item(.tools)
            item(.settings)
        }
        .padding(.vertical, 14)
        // Never taller than offered: over the keyboard five tabs don't fit and pushed the whole screen up.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .vertical)
    }

    private func item(_ tab: AppTab) -> some View {
        let on = selection == tab
        return Button { selection = tab } label: {
            Image(systemName: tab.icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(on ? Color.hlAccent : Color.hlMuted)
                .frame(width: 40, height: 34)
                .background(on ? Color.hlAccent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 10))
                // Three of them fit above the cut-out.
                .frame(maxWidth: .infinity).frame(height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Color.hlBg.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.hlAccent)
                Text(L("Hype is locked")).font(.title3.bold())
                Button {
                    unlock()
                } label: {
                    Label(L("Unlock ({0})", Biometrics.name), systemImage: "faceid")
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .background(Color.hlAccent.opacity(0.15), in: Capsule())
                }
            }
        }
        .task { unlock() }
    }

    private func unlock() {
        Task {
            if await Biometrics.authenticate(reason: L("Unlock Hype")) { model.locked = false }
        }
    }
}
