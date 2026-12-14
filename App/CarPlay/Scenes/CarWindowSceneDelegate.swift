import UIKit

@MainActor
final class CarWindowSceneDelegate: UIResponder, UIWindowSceneDelegate {
    // The signed browser target declares this same role in its scene manifest.
    static let role = UISceneSession.Role(rawValue: "UIWindowSceneSessionRoleCarPlay")
    var window: UIWindow?
    private var browser: CarWindowBrowserController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard session.role == Self.role, let windowScene = scene as? UIWindowScene else { return }
        let browser = CarWindowBrowserController()
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = CarDashboardPalette.ink
        window.rootViewController = browser
        self.browser = browser
        self.window = window
        window.makeKeyAndVisible()
        NSLog("CarPlayVideo car browser window connected, role=%@", session.role.rawValue)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        // The same session can be reactivated when the head unit switches apps.
        guard let window, window.windowScene === scene, window.isHidden else { return }
        window.makeKeyAndVisible()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        browser?.resetForInactivity()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        browser = nil
        NSLog("CarPlayVideo car browser window disconnected")
    }
}

#if CARPLAYVIDEO_CARPLAY_WINDOW
@MainActor
final class CarWindowAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == CarWindowSceneDelegate.role {
            let configuration = UISceneConfiguration(name: "CarPlay Browser", sessionRole: session.role)
            configuration.sceneClass = UIWindowScene.self
            configuration.delegateClass = CarWindowSceneDelegate.self
            return configuration
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}
#endif
