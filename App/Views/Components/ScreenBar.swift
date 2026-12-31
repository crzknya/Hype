import SwiftUI
import UIKit

extension EnvironmentValues {
    /// How far a bar at the top of the screen may rise into the safe area: under the camera cut-out it leaves an empty strip.
    @Entry var barLift: CGFloat = 0
}

extension View {
    /// Lists and forms leave an empty strip above their first section.
    func compactTop() -> some View { contentMargins(.top, 8, for: .scrollContent) }

    /// The bar at the top of a screen: lower than the system one and closer to the clock, so more of the screen
    /// is left for its content. In landscape the system bar stays, or none where the screen has its own row.
    /// - Parameters:
    ///   - back: a screen opened from another one; false for the first screen of a tab and full-screen covers.
    ///   - fill: the centre takes the whole width between the buttons (a search field).
    func screenBar<L: View, C: View, T: View>(
        _ title: String, back: Bool = true, fill: Bool = false, landscape: Visibility = .automatic,
        @ViewBuilder leading: () -> L = { EmptyView() },
        @ViewBuilder center: () -> C = { EmptyView() },
        @ViewBuilder trailing: () -> T = { EmptyView() }
    ) -> some View {
        modifier(ScreenBar(title: title, back: back, fill: fill, inLandscape: landscape,
                           leading: leading(), center: center(), trailing: trailing()))
    }
}

struct ScreenBar<Leading: View, Center: View, Trailing: View>: ViewModifier {
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.barLift) private var lift
    let title: String
    let back: Bool
    let fill: Bool
    let inLandscape: Visibility
    let leading: Leading
    let center: Center
    let trailing: Trailing

    func body(content: Content) -> some View {
        let turned = vSize == .compact
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                if !turned {
                    row
                        .frame(height: BarIcon.size)
                        .padding(.horizontal, 16)
                        .padding(.top, -lift)
                        .padding(.bottom, 4)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(turned ? inLandscape : .hidden, for: .navigationBar)
            .toolbar {
                if turned && hasLeading { ToolbarItem(placement: .topBarLeading) { leading } }
                if turned && hasCenter { ToolbarItem(placement: .principal) { center } }
                if turned && hasTrailing { ToolbarItem(placement: .topBarTrailing) { trailing } }
            }
            .background { SwipeBack().frame(width: 0, height: 0) }
    }

    // An empty toolbar item would still get a glass button.
    private var hasLeading: Bool { Leading.self != EmptyView.self }
    private var hasCenter: Bool { Center.self != EmptyView.self }
    private var hasTrailing: Bool { Trailing.self != EmptyView.self }

    @ViewBuilder
    private var row: some View {
        if fill {
            HStack(spacing: 8) {
                if back { BackButton() }
                leading
                center
                trailing
            }
        } else {
            ZStack {
                Group {
                    if hasCenter {
                        center
                    } else {
                        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, BarIcon.size + 8)
                HStack(spacing: 8) {
                    if back { BackButton() }
                    leading
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
    }
}

/// Icon button of a ScreenBar.
struct BarButton: View {
    let icon: String
    let label: String
    var color = Color.hlAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) { BarIcon(name: icon) }
            .buttonStyle(.plain)
            .foregroundStyle(color)
            .accessibilityLabel(label)
    }
}

struct BarIcon: View {
    static let size: CGFloat = 36
    @Environment(\.verticalSizeClass) private var vSize
    let name: String

    var body: some View {
        if vSize == .compact {
            // In the system bar, which draws the glass itself.
            Image(systemName: name)
        } else {
            Image(systemName: name)
                .font(.system(size: 15, weight: .medium))
                .frame(width: Self.size, height: Self.size)
                .glassEffect(.regular.interactive(), in: .circle)
                // Easier to hit than it looks.
                .contentShape(Circle().inset(by: -4))
        }
    }
}

private struct BackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BarButton(icon: "chevron.left", label: L("Back")) { dismiss() }
    }
}

/// Going back with a swipe from the edge: UIKit turns it off along with the system bar. The first screen of a stack
/// needs it too: without a delegate the gesture would start there, with nothing to go back to, and hang the stack.
struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // Every screen of the stack takes the gesture over when it appears; the delegate is not retained.
            guard let pop = navigationController?.interactivePopGestureRecognizer else { return }
            pop.delegate = self
            pop.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
