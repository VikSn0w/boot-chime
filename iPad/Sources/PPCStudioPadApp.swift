import SwiftUI
import UIKit

// A UIKit scene around the SwiftUI views, because pointer lock (capturing the
// mouse for Leopard) is only granted to a scene's root view controller and
// whatever it names as its child for pointer lock.

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = RootController(rootView: ContentView())
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        ScreenViewController.current?.releaseAll()
        VMEngine.shared.enterBackground()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        VMEngine.shared.enterForeground()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        ScreenViewController.current?.releaseAll()
    }
}

final class RootController: UIHostingController<ContentView> {
    override var childViewControllerForPointerLock: UIViewController? { ScreenViewController.current }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
}
