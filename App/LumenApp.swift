import SwiftUI
#if os(iOS)
import UIKit

/// 方向控制：非播放页 iPhone 保持竖屏，播放页放开横屏。
/// iPad 始终全方向（大屏横竖都常用）。
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var playerActive = false

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return Self.playerActive ? [.portrait, .landscape] : .portrait
    }
}

enum OrientationController {
    @MainActor static func setPlayerActive(_ active: Bool) {
        AppDelegate.playerActive = active
        refreshSupportedOrientations()
    }

    /// 请求转到横屏/竖屏（手动全屏按钮与离开播放页回竖屏用）。
    @MainActor static func request(landscape: Bool) {
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        let mask: UIInterfaceOrientationMask = landscape ? .landscape : .portrait
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.requestGeometryUpdate(
                .iOS(interfaceOrientations: mask)) { _ in }
        }
        refreshSupportedOrientations()
    }

    @MainActor private static func refreshSupportedOrientations() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?
                    .setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}
#endif

@main struct LumenApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(store) }
    }
}
