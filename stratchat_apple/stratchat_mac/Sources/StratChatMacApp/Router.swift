import StratChatAppleShared
import SwiftUI

enum SheetRoute: Hashable, Identifiable {
  case group(conversationID: String?)
  case scan
  case profile
  var id: Self { self }
}

@MainActor @Observable final class Router {
  var sheet: SheetRoute?
  func present(_ route: SheetRoute) { sheet = route }
  func dismiss() { sheet = nil }
}

@MainActor
struct RouteFactory {
  let store: StratChatStore
  let router: Router

  @ViewBuilder func sheet(_ route: SheetRoute) -> some View {
    switch route {
    case .group(let id):
      if let id {
        if let chat = ChatViewModel(store, id: id).conversation {
          GroupEditor(store: store, chat: chat, close: router.dismiss)
        } else {
          ContentUnavailableView(tr("ui.cannotOpenThisChatRightNow"), systemImage: "bubble.left")
            .sheetClose(action: router.dismiss)
        }
      } else {
        GroupEditor(store: store, close: router.dismiss)
      }
    case .scan: ScanView(store: store, close: router.dismiss)
    case .profile: ProfileEditor(store: store, name: store.snapshot.user?.label ?? "")
    }
  }

  @ViewBuilder func detail(_ id: String) -> some View {
    if let chat = ChatViewModel(store, id: id).conversation {
      ChatDetailView(store: store, conversation: chat).id(id)
    } else {
      ContentUnavailableView(tr("ui.cannotOpenThisChatRightNow"), systemImage: "bubble.left")
    }
  }
}
