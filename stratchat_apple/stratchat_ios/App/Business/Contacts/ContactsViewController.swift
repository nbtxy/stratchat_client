import StratChatAppleShared
import UIKit

final class ContactsViewController: SearchableListController {
  private enum Section {
    case requests
    case people(ContactDirectory.Section)
  }

  private let footer = UILabel()
  private lazy var model = ContactsViewModel(store)
  private var sections: [Section] = []
  private var indexTitles: [String] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.contacts")
    search.searchBar.placeholder = tr("ui.searchContacts")
    // Keep a horizontal swipe within a row from ending as a tap that creates a DM.
    let swipe = UISwipeGestureRecognizer(
      target: search.searchBar, action: #selector(UIResponder.resignFirstResponder))
    swipe.direction = .left
    swipe.cancelsTouchesInView = true
    tableView.addGestureRecognizer(swipe)
    // A nonzero table header replaces UIKit's default inset above the first group.
    tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    footer.frame.size.height = 58
    footer.textAlignment = .center
    footer.font = .preferredFont(forTextStyle: .subheadline)
    footer.textColor = .secondaryLabel
    tableView.tableFooterView = footer
    let add = UIBarButtonItem(
      image: UIImage(systemName: "person.badge.plus"),
      primaryAction: UIAction(title: tr("ui.addFriend")) { [weak self] _ in
        self?.finishSearch { [weak self] in self?.router.push(.addFriend(email: nil)) }
      })
    add.accessibilityLabel = tr("ui.addFriend")
    navigationItem.rightBarButtonItems = [add, FriendScanner.button(for: self)]
  }

  override func render() {
    sections = query.isEmpty ? [.requests] : []
    let people = model.sections(matching: query)
    sections += people.map(Section.people)
    indexTitles =
      query.isEmpty && !people.isEmpty
      ? [UITableView.indexSearch] + people.map(\.title) : []
    if query.isEmpty {
      footer.text = tr("ui.contactsArg", String(model.friends.friends.count))
    } else {
      footer.text = people.isEmpty ? tr("ui.noMatchingContacts") : nil
    }
    super.render()
  }

  override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
    indexTitles.isEmpty ? nil : indexTitles
  }
  override func tableView(
    _ tableView: UITableView, sectionForSectionIndexTitle title: String,
    at index: Int
  ) -> Int {
    if index == 0 {
      tableView.setContentOffset(
        CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
      return NSNotFound
    }
    return index
  }

  override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
  override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
    if case .requests = sections[section] { return .leastNormalMagnitude }
    return UITableView.automaticDimension
  }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    switch sections[section] {
    case .requests: 1
    case .people(let group): group.users.count
    }
  }
  override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String?
  {
    switch sections[section] {
    case .people(let group): group.title
    case .requests: nil
    }
  }

  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    switch sections[path.section] {
    case .requests:
      let count = model.friends.incoming.count
      let cell = row(tr("ui.friendRequests"), icon: "envelope", accessory: .disclosureIndicator)
      if count > 0 {
        let badge = UILabel()
        badge.text = count > 99 ? "99+" : String(count)
        badge.textColor = .white
        badge.font = .preferredFont(forTextStyle: .caption1)
        badge.textAlignment = .center
        badge.backgroundColor = .systemRed
        badge.frame.size = CGSize(
          width: max(20, badge.intrinsicContentSize.width + 10), height: 20)
        badge.layer.cornerRadius = 10
        badge.clipsToBounds = true
        cell.accessoryView = badge
      }
      return cell
    case .people(let group):
      let user = group.users[path.row]
      return row(
        user.label, user.email, icon: "person.circle.fill", avatar: user.avatar_url,
        accessory: .disclosureIndicator)
    }
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    switch sections[path.section] {
    case .requests:
      finishSearch { [weak self] in self?.router.push(.friendRequests) }
    case .people(let group):
      let user = group.users[path.row]
      finishSearch { [weak self] in self?.model.message(user) }
    }
  }
}
