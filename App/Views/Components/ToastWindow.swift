import SwiftUI
import UIKit

/// Toasts live in their own window above everything, so messages from inside sheets (errors of a withdrawal,
/// a vault deposit, …) are visible: in the root view they were drawn underneath the open sheet.
@MainActor
enum ToastWindow {
    private static var window: UIWindow?

    static func install(_ model: AppModel) {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ??
                UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let host = UIHostingController(rootView: ToastLayer().environment(model))
        host.view.backgroundColor = .clear
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.rootViewController = host
        // Purely visual: touches go to the app below (toasts dismiss themselves).
        w.isUserInteractionEnabled = false
        w.isHidden = false
        window = w
    }
}

private struct ToastLayer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack {
            if let t = model.toast {
                ToastView(toast: t)
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.spring(duration: 0.3), value: model.toast)
        .preferredColorScheme(model.theme.isDark ? .dark : .light)
    }
}
