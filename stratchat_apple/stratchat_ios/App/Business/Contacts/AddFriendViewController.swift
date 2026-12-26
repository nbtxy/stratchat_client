import StratChatAppleShared
import UIKit

final class AddFriendViewController: ListController, UISearchBarDelegate {
  private let search = UISearchBar()
  private lazy var model = ContactsViewModel(store)
  private var firstAppearance = true
  private let initialEmail: String?

  init(_ environment: AppEnvironment, _ router: Router, email: String?) {
    initialEmail = email
    super.init(environment, router)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.addFriend")
    navigationItem.largeTitleDisplayMode = .never
    navigationItem.rightBarButtonItem = FriendScanner.button(for: self)
    search.placeholder = tr("ui.enterYourFriendsFullEmailAddress2")
    search.delegate = self
    search.searchBarStyle = .minimal
    search.autocapitalizationType = .none
    search.keyboardType = .emailAddress
    search.autocorrectionType = .no
    search.sizeToFit()
    tableView.tableHeaderView = search
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard firstAppearance else { return }
    firstAppearance = false
    if let initialEmail { lookup(initialEmail) } else { search.becomeFirstResponder() }
  }

  func lookup(_ email: String) {
    search.text = email
    search.resignFirstResponder()
    model.clear()
    render()
    model.search(email) { [weak self] in self?.render() }
  }
  func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { lookup(searchBar.text ?? "") }
  func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
    model.clear()
    render()
  }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    model.results.count
  }
  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    let user = model.results[path.row]
    return row(user.label, tr("ui.sendFriendRequest"), icon: "person.badge.plus", avatar: user.avatar_url)
  }
  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    let user = model.results[path.row]
    confirm(tr("ui.addArgAsAFriend", user.label), action: tr("ui.sendRequest")) { [weak self] in
      self?.model.invite(user) { [weak self] in
        self?.search.text = ""
        self?.render()
      }
    }
  }
}
