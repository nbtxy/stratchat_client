import StratChatAppleShared
import UIKit

final class InboxViewController: SearchableListController {
  private var chats = [ConversationItem]()
  private var matches = [UserProfile]()
  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.chats")
    search.searchBar.placeholder = tr("ui.searchContactsOrGroups")
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      image: UIImage(systemName: "plus.circle"),
      menu: UIMenu(children: [
        UIAction(title: tr("ui.addFriend"), image: UIImage(systemName: "person.badge.plus")) { [weak self] _ in
          self?.router.push(.addFriend(email: nil))
        },
        UIAction(title: tr("ui.newGroup"), image: UIImage(systemName: "person.2")) { [weak self] _ in
          guard let self else { return }
          router.push(.group(conversationID: nil))
        },
      ]))
    navigationItem.rightBarButtonItem?.accessibilityLabel = tr("ui.newChat")
  }
  override func render() {
    let model = InboxViewModel(store, query: query)
    chats = model.chats
    matches = model.matches
    if chats.isEmpty && matches.isEmpty {
      var empty = UIContentUnavailableConfiguration.empty()
      empty.image = UIImage(systemName: "bubble.left.and.bubble.right")
      empty.text = query.isEmpty ? tr("ui.noMessagesYet") : tr("ui.noMatchingChats")
      empty.secondaryText = query.isEmpty ? tr("ui.startAChatFromContactsOr") : nil
      contentUnavailableConfiguration = empty
    } else {
      contentUnavailableConfiguration = nil
    }
    super.render()
  }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    chats.count + matches.count
  }
  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    guard path.row < chats.count else {
      let user = matches[path.row - chats.count]
      return row(user.label, tr("ui.startChat"), icon: "person.circle.fill", avatar: user.avatar_url)
    }
    let c = chats[path.row]
    let draft = store.drafts[c.id] ?? ""
    let cell = row(
      c.displayTitle(currentUserId: store.snapshot.user?.user_id),
      draft.isEmpty ? c.last_preview ?? tr("ui.noMessagesYet") : tr("ui.draft") + draft,
      icon: c.type == "group" ? "person.2.circle.fill" : "person.circle.fill",
      avatar: c.type == "group"
        ? nil : c.members?.first { $0.principal_id != store.snapshot.user?.user_id }?.avatar_url)
    let time = UILabel()
    time.font = .preferredFont(forTextStyle: .caption1)
    time.textColor = .secondaryLabel
    time.text = c.updated_at.chatTime
    let stack = UIStackView(arrangedSubviews: [time])
    stack.axis = .vertical
    stack.spacing = 5
    stack.alignment = .trailing
    if let n = c.unread_count, n > 0 {
      let badge = UILabel()
      badge.text = n > 99 ? " 99+ " : "  \(n)  "
      badge.font = .preferredFont(forTextStyle: .caption1)
      badge.textColor = .white
      badge.backgroundColor = .systemRed
      badge.layer.cornerRadius = 8
      badge.clipsToBounds = true
      stack.addArrangedSubview(badge)
    }
    stack.frame.size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    cell.accessoryView = stack
    return cell
  }
  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    if path.row < chats.count {
      let id = chats[path.row].id
      finishSearch { [weak self] in self?.store.navigate(.chat(id)) }
    } else {
      let id = matches[path.row - chats.count].user_id
      finishSearch { [weak self] in self?.store.openDM(peerUserId: id) }
    }
  }
  override func tableView(
    _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath
  ) -> UISwipeActionsConfiguration? {
    guard path.row < chats.count else { return nil }
    let chat = chats[path.row]
    let action = UIContextualAction(style: .destructive, title: tr("ui.remove")) { [weak self] _, _, done in
      done(false)
      self?.confirm(tr("ui.removeThisChatFromTheList"), action: tr("ui.remove"), destructive: true) {
        self?.store.removeFromInbox(chat)
      }
    }
    return UISwipeActionsConfiguration(actions: [action])
  }
}
