import SwiftUI
import UserNotifications

@main
struct HypeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        BackgroundAlerts.register()
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        ThemeAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.theme.isDark ? .dark : .light)
                .task {
                    model.start()
                    // Say which build is running after an update, so it's clear the new IPA is installed.
                    let seen = UserDefaults.standard.string(forKey: "lastSeenBuild")
                    if seen != BuildInfo.build {
                        UserDefaults.standard.set(BuildInfo.build, forKey: "lastSeenBuild")
                        if seen != nil { model.show(.success, L("Updated to build {0}", BuildInfo.build)) }
                    }
                }
                .onChange(of: phase) { _, p in
                    switch p {
                    case .active: model.sceneActive(true)
                    case .background: model.sceneActive(false)
                    default: model.sceneInactive()
                    }
                    if p == .background { BackgroundAlerts.schedule() }
                }
        }
    }
}

/// The app is portrait (the full-screen charts unlock landscape while open) or, with the landscape layout, landscape.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}

@MainActor
enum OrientationLock {
    /// Orientation of the app's own screens, from the trade screen layout. Read from the settings directly:
    /// the system asks for it before the model exists.
    private(set) static var base: UIInterfaceOrientationMask =
        UserDefaults.standard.string(forKey: "tradeLayout") == TradeLayout.landscape.rawValue ? .landscape : .portrait
    static var mask: UIInterfaceOrientationMask = base

    static func setLandscape(_ on: Bool) {
        base = on ? .landscape : .portrait
        allow(base, rotateTo: base)
    }

    /// A full-screen chart follows the phone; in the landscape layout everything stays landscape.
    static func chartOpened() {
        if base == .portrait { allow(.allButUpsideDown) }
    }

    static func chartClosed() {
        if base == .portrait { allow(.portrait, rotateTo: .portrait) }
    }

    /// The camera cut-out is on the left side of the screen (home indicator side on the right).
    static var cutoutOnLeft: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.effectiveGeometry.interfaceOrientation == .landscapeRight
    }

    /// Allows the given orientations; `rotateTo` also turns the screen (e.g. back to portrait on close).
    static func allow(_ m: UIInterfaceOrientationMask, rotateTo: UIInterfaceOrientationMask? = nil) {
        mask = m
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var vc = window.rootViewController
                while let c = vc {
                    c.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = c.presentedViewController
                }
            }
            if let rotateTo { scene.requestGeometryUpdate(.iOS(interfaceOrientations: rotateTo)) { _ in } }
        }
    }
}

/// Bars use the system iOS 26 Liquid Glass look; only the title colors are themed.
enum ThemeAppearance {
    static func apply() {
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        UINavigationBar.appearance().scrollEdgeAppearance = edge
    }
}
