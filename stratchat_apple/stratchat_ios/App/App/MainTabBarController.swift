import StratChatAppleShared
import UIKit

/// The tab container is the first page of the only workspace navigation stack.
final class WorkspaceNavigationController: UINavigationController, StoreScreen,
  UINavigationControllerDelegate
{
  private let store: StratChatStore
  private let model: WorkspaceViewModel
  private let factory: RouteFactory
  private lazy var router = Router(self, factory: factory)
  private lazy var tabs = MainTabBarController(store, router: router, factory: factory)
  private var displayedID: String?
  private var displayedTab: WorkspaceTab?

  init(_ environment: AppEnvironment) {
    store = environment.store
    model = WorkspaceViewModel(environment.store)
    factory = AppRouteRegister.factory(environment)
    super.init(nibName: nil, bundle: nil)
    setViewControllers([tabs], animated: false)
    delegate = self
  }
  required init?(coder: NSCoder) { fatalError() }

  func render() {
    let tab = store.navigation.tab
    let changedTab = displayedTab != nil && displayedTab != tab
    displayedTab = tab
    tabs.update(tab, unread: model.unread, pending: model.pending)

    let id = model.visibleChat
    let changedChat = id != displayedID
    displayedID = id
    if changedChat { store.openConversation(id ?? "") }
    if tab == .contacts, !store.friendQuery.isEmpty {
      let email = store.friendQuery
      store.friendQuery = ""
      if let addFriend = topViewController as? AddFriendViewController {
        addFriend.lookup(email)
      } else {
        router.reset(to: .addFriend(email: email))
      }
    } else if changedChat || (changedTab && topViewController !== tabs) {
      router.reset(to: id.map(Route.chat))
    }
    if let page = topViewController, page.isViewLoaded {
      (page as? StoreScreen)?.render()
    }
  }

  func navigationController(
    _ navigationController: UINavigationController, didShow page: UIViewController, animated: Bool
  ) {
    // A cancelled edge swipe still shows the detail. Only commit a completed return.
    guard page === tabs, topViewController === tabs, let id = displayedID,
      model.visibleChat == id
    else { return }
    displayedID = nil
    store.navigate(.closeChat)
    store.openConversation("")
  }
}

final class MainTabBarController: UITabBarController, UITabBarControllerDelegate, StoreScreen {
  private let store: StratChatStore
  private let pages:
    (inbox: UIViewController, contacts: UIViewController, account: UIViewController)
  private let workspaceTabs: [WorkspaceTab] = [.chats, .contacts, .account]

  init(_ store: StratChatStore, router: Router, factory: RouteFactory) {
    self.store = store
    pages = factory.tabs(router)
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    definesPresentationContext = true
    navigationItem.largeTitleDisplayMode = .never
    // The outer navigation controller cannot see the tab bar inside its root page.
    navigationItem.preferredSearchBarPlacement = .stacked
    if #available(iOS 26.0, *) {
      navigationItem.searchBarPlacementAllowsToolbarIntegration = false
    }
    navigationItem.hidesSearchBarWhenScrolling = false
    for (page, label, image) in [
      (pages.inbox, tr("ui.chats"), "bubble.left.and.bubble.right"),
      (pages.contacts, tr("ui.contacts"), "person.2"),
      (pages.account, tr("ui.me2"), "person.crop.circle"),
    ] {
      page.tabBarItem = UITabBarItem(
        title: label, image: UIImage(systemName: image),
        selectedImage: UIImage(systemName: image + ".fill"))
    }
    viewControllers = [pages.inbox, pages.contacts, pages.account]
    delegate = self
    syncNavigationItem()
  }

  func update(_ tab: WorkspaceTab, unread: Int, pending: Int) {
    loadViewIfNeeded()
    if let index = workspaceTabs.firstIndex(of: tab), selectedIndex != index {
      selectedIndex = index
      syncNavigationItem()
    }
    viewControllers?[0].tabBarItem.badgeValue = unread > 0 ? String(unread) : nil
    viewControllers?[1].tabBarItem.badgeValue = pending > 0 ? String(pending) : nil
  }

  func render() { (selectedViewController as? StoreScreen)?.render() }

  func tabBarController(
    _ tabBarController: UITabBarController, didSelect viewController: UIViewController
  ) {
    guard workspaceTabs.indices.contains(selectedIndex) else { return }
    syncNavigationItem()
    store.navigate(.tab(workspaceTabs[selectedIndex]))
  }

  // UIKit reads the stack root's navigationItem, not the selected child's.
  private func syncNavigationItem() {
    guard let page = selectedViewController else { return }
    page.loadViewIfNeeded()
    let item = page.navigationItem
    navigationItem.title = item.title
    navigationItem.leftBarButtonItems = item.leftBarButtonItems
    navigationItem.rightBarButtonItems = item.rightBarButtonItems
    let search = (page as? SearchableListController)?.search
    if navigationItem.searchController !== search {
      navigationItem.searchController?.isActive = false
      navigationItem.searchController = search
    }
  }
}
