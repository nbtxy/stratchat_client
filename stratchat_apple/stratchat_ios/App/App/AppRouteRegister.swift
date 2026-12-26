import StratChatAppleShared
import UIKit

@MainActor
enum AppRouteRegister {
  static func root(_ route: RootRoute, environment: AppEnvironment) -> UIViewController {
    switch route {
    case .workspace: return WorkspaceNavigationController(environment)
    case .login, .profile:
      return UINavigationController(
        rootViewController:
          LoginViewController(environment.store, profile: route == .profile))
    }
  }

  static func factory(_ environment: AppEnvironment) -> RouteFactory {
    RouteFactory { router in
      (
        InboxViewController(environment, router, style: .plain),
        ContactsViewController(environment, router),
        AccountViewController(environment, router)
      )
    } controller: { route, router in
      let store = environment.store
      switch route {
      case .friendRequests: return FriendRequestsViewController(environment, router)
      case .addFriend(let email): return AddFriendViewController(environment, router, email: email)
      case .profile: return ProfileViewController(store, router: router)
      case .inviteCode(let url, let title):
        return InviteCodePage.make(url, title: title ?? store.snapshot.user?.label)
      case .chat(let id):
        return ChatViewController(environment, router: router, id: id)
      case .group(let id):
        let chat = id.flatMap { ChatViewModel(store, id: $0).conversation }
        guard id == nil || chat != nil else { return nil }
        return GroupViewController(store, router: router, chat: chat)
      }
    }
  }
}
