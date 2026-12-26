import StratChatAppleShared
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  private var store: StratChatStore?

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions
  ) {
    guard let scene = scene as? UIWindowScene,
      let environment = (UIApplication.shared.delegate as? AppDelegate)?.environment
    else { return }
    store = environment.store
    let window = UIWindow(windowScene: scene)
    window.tintColor = AppColor.accent
    window.rootViewController = RootViewController(environment: environment)
    self.window = window
    window.makeKeyAndVisible()
    if let url = options.urlContexts.first?.url ?? options.userActivities.first?.webpageURL {
      store?.handleUniversalLink(url)
    }
    if let response = options.notificationResponse {
      var info = [String: String]()
      for (key, value) in response.notification.request.content.userInfo {
        if let key = key as? String { info[key] = value as? String }
      }
      store?.handleNotification(info)
    }
  }
  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    if let url = contexts.first?.url { store?.handleUniversalLink(url) }
  }
  func scene(_ scene: UIScene, continue activity: NSUserActivity) {
    if let url = activity.webpageURL { store?.handleUniversalLink(url) }
  }
  func sceneDidBecomeActive(_ scene: UIScene) { store?.setForeground(true) }
  func sceneWillResignActive(_ scene: UIScene) { store?.setForeground(false) }
}
