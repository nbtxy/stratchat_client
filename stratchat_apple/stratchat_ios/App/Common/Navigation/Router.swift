import UIKit

enum Route: Hashable {
  case chat(String)
  case group(conversationID: String?)
  case friendRequests
  case addFriend(email: String?)
  case profile
  case inviteCode(URL, title: String? = nil)
}

@MainActor
final class Router {
  private weak var navigationController: UINavigationController?
  private let factory: RouteFactory
  init(_ controller: UINavigationController, factory: RouteFactory) {
    navigationController = controller
    self.factory = factory
  }
  func push(_ route: Route) {
    guard let page = factory.controller(route, self) else { return }
    navigationController?.pushViewController(page, animated: true)
  }
  func pop() { navigationController?.popViewController(animated: true) }
  func reset(to route: Route?) {
    guard let nav = navigationController, let root = nav.viewControllers.first else { return }
    let page = route.flatMap { factory.controller($0, self) }
    nav.setViewControllers(
      [root] + (page.map { [$0] } ?? []), animated: nav.viewIfLoaded?.window != nil)
  }
}

@MainActor
struct RouteFactory {
  let tabs:
    @MainActor (Router) -> (
      inbox: UIViewController, contacts: UIViewController, account: UIViewController
    )
  let controller: @MainActor (Route, Router) -> UIViewController?
}
