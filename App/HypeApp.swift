import SwiftUI
import UserNotifications

@main
struct HypeApp: App {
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

/// The phone's orientation, as far as SwiftUI doesn't tell it.
@MainActor
enum PhoneTurn {
    private static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        // The toast window lies above and never presents anything.
        return scene?.windows.first { $0.windowLevel == .normal }
    }

    /// The camera cut-out is on the left side of the screen.
    static var cutoutOnLeft: Bool {
        window?.windowScene?.effectiveGeometry.interfaceOrientation == .landscapeRight
    }

    /// A sheet, a full-screen chart or a dialog is open.
    static var somethingPresented: Bool { window?.rootViewController?.presentedViewController != nil }

    /// Something is open on top of the sheet.
    static var sheetCovered: Bool {
        window?.rootViewController?.presentedViewController?.presentedViewController != nil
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
