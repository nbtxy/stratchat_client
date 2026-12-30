import Kingfisher
import StratChatAppleShared
import UIKit

final class GroupViewController: UITableViewController, StoreScreen {
  private let store: StratChatStore
  private let router: Router
  private let chatID: String?
  private let name = UITextField.field(tr("ui.groupName"))
  private var selected = Set<String>()
  private var friends: [UserProfile] = []

  private var chat: ConversationItem? {
    guard let chatID else { return nil }
    return store.snapshot.conversations.first { $0.id == chatID }
  }
  private var model: GroupViewModel { GroupViewModel(store, chat: chat) }
  private var isOwner: Bool { model.isOwner }

  init(_ store: StratChatStore, router: Router, chat: ConversationItem?) {
    self.store = store
    self.router = router
    self.chatID = chat?.id
    super.init(style: .insetGrouped)
    self.friends = GroupViewModel(store, chat: chat).available
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 52
    if chatID == nil {
      title = tr("ui.newGroup")
      navigationItem.rightBarButtonItem = UIBarButtonItem(
        title: tr("ui.create"), primaryAction: UIAction { [weak self] _ in self?.createGroup() })
      let header = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
      name.translatesAutoresizingMaskIntoConstraints = false
      header.addSubview(name)
      NSLayoutConstraint.activate([
        name.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor),
        name.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
        name.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      ])
      tableView.tableHeaderView = header
    } else {
      render()
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    render()
  }

  func render() {
    if let chat {
      let count = chat.members?.count ?? 0
      title = tr("group.infoTitle", String(count))
    } else if chatID == nil {
      friends = model.available
    }
    tableView.reloadData()
  }

  override func numberOfSections(in tableView: UITableView) -> Int {
    chatID == nil ? 1 : 3
  }

  override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String?
  {
    chatID == nil ? tr("ui.inviteFriends") : nil
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    if chatID == nil { return friends.count }
    switch section {
    case 0: return 1
    case 1: return 2
    default: return 2
    }
  }

  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    if chatID == nil {
      let cell = AvatarCell(style: .default, reuseIdentifier: nil)
      let friend = friends[path.row]
      var content = cell.defaultContentConfiguration()
      content.text = friend.label
      content.image = UIImage(systemName: "person.circle.fill")
      cell.accessoryType = selected.contains(friend.user_id) ? .checkmark : .none
      cell.configure(content, avatar: store.avatarURL(friend.avatar_url)) { [weak self] image in
        self?.present(MessagePreviewController(image: image), animated: true)
      }
      return cell
    }

    if path.section == 0 {
      let cell = GroupMemberGridCell(style: .default, reuseIdentifier: nil)
      cell.selectionStyle = .none
      let canRemove = isOwner && !model.removableMembers.isEmpty
      cell.configure(
        members: chat?.members ?? [],
        avatarURL: { [weak self] in self?.store.avatarURL($0) },
        onAdd: { [weak self] in self?.openInvitePicker() },
        onRemove: canRemove ? { [weak self] in self?.openRemovePicker() } : nil
      )
      return cell
    }

    if path.section == 1 {
      if path.row == 0 {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = tr("ui.groupName")
        content.secondaryText = chat?.title ?? tr("ui.chat")
        cell.contentConfiguration = content
        cell.accessoryType = isOwner ? .disclosureIndicator : .none
        cell.selectionStyle = isOwner ? .default : .none
        return cell
      } else {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = tr("group.qrCode")
        cell.contentConfiguration = content
        let qrIcon = UIImageView(image: UIImage(systemName: "qrcode"))
        qrIcon.tintColor = .secondaryLabel
        qrIcon.sizeToFit()
        let accessory = UIStackView(arrangedSubviews: [
          qrIcon,
          UIImageView(
            image: UIImage(
              systemName: "chevron.right",
              withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))),
        ])
        accessory.spacing = 8
        accessory.alignment = .center
        accessory.arrangedSubviews.last?.tintColor = .tertiaryLabel
        accessory.frame.size = accessory.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        cell.accessoryView = accessory
        return cell
      }
    }

    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    var content = cell.defaultContentConfiguration()
    content.text = path.row == 0 ? tr("ui.removeChat") : tr("group.leave")
    content.textProperties.color = .systemRed
    content.textProperties.alignment = .center
    cell.contentConfiguration = content
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    if chatID == nil {
      let id = friends[path.row].user_id
      if !selected.insert(id).inserted { selected.remove(id) }
      tableView.reloadRows(at: [path], with: .none)
      return
    }
    if path.section == 1 {
      if path.row == 0 {
        guard isOwner else { return }
        promptRename()
      } else if path.row == 1 {
        let groupTitle = chat?.title ?? tr("group.qrCode")
        withLoading(tr("common.loading")) { [weak self] done in
          self?.model.inviteURL(completed: done)
        } completion: { [weak self] url in
          guard let self, let url else { return }
          router.push(.inviteCode(url, title: groupTitle))
        }
      }
    } else if path.section == 2, let chat {
      if path.row == 0 {
        confirm(tr("ui.removeFromChatList"), action: tr("ui.remove"), destructive: true) { [weak self] in
          self?.store.removeFromInbox(chat)
          self?.router.pop()
        }
      } else {
        let message =
          isOwner && (chat.members?.count ?? 0) > 1
          ? tr("group.leaveOwnerConfirm")
          : tr("group.leaveConfirm")
        confirm(message, action: tr("group.leave"), destructive: true) { [weak self] in
          guard let self else { return }
          withLoading(tr("group.leaving")) { [weak self] done in
            self?.model.leave(completed: done)
          } completion: { [weak self] ok in
            guard let self, ok, self.navigationController?.topViewController === self else { return }
            self.navigationController?.popToRootViewController(animated: true)
          }
        }
      }
    }
  }

  private func openInvitePicker() {
    guard let chat else { return }
    let picker = GroupInvitePickerController(store: store, chat: chat)
    navigationController?.pushViewController(picker, animated: true)
  }

  private func openRemovePicker() {
    guard let chat, isOwner else { return }
    let picker = GroupRemoveMemberPickerController(store: store, chat: chat)
    navigationController?.pushViewController(picker, animated: true)
  }

  private func promptRename() {
    let alert = UIAlertController(title: tr("group.renameTitle"), message: nil, preferredStyle: .alert)
    alert.addTextField { [weak self] field in
      field.placeholder = tr("ui.groupName")
      field.text = self?.chat?.title ?? ""
      field.clearButtonMode = .whileEditing
    }
    alert.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
    alert.addAction(
      UIAlertAction(title: tr("ui.save"), style: .default) { [weak self] _ in
        guard let self, let text = alert.textFields?.first?.text else { return }
        let trimmed = text.trimmed
        guard !trimmed.isEmpty, trimmed != (chat?.title ?? "") else { return }
        withLoading(tr("common.saving")) { [weak self] done in
          self?.model.rename(trimmed, completed: done)
        } completion: { [weak self] ok in
          if ok { self?.render() }
        }
      })
    present(alert, animated: true)
  }

  private func createGroup() {
    navigationItem.rightBarButtonItem?.isEnabled = false
    model.submit(title: name.text ?? "", ids: selected) { [weak self] ok in
      guard let self else { return }
      navigationItem.rightBarButtonItem?.isEnabled = true
      if ok, navigationController?.topViewController === self {
        router.pop()
      }
    }
  }
}

private final class GroupMemberGridCell: UITableViewCell {
  private let grid = UIStackView()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    grid.axis = .vertical
    grid.spacing = 14
    grid.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(grid)
    NSLayoutConstraint.activate([
      grid.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
      grid.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
      grid.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
      grid.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }

  func configure(
    members: [ConversationMemberItem],
    avatarURL: (String?) -> URL?,
    onAdd: @escaping () -> Void,
    onRemove: (() -> Void)? = nil
  ) {
    for view in grid.arrangedSubviews { view.removeFromSuperview() }
    let columns = 5
    var items: [UIView] = members.map { member in
      makeMemberTile(name: member.display_name ?? tr("ui.member"), url: avatarURL(member.avatar_url))
    }
    items.append(makeActionTile(symbol: "plus", label: tr("ui.inviteFriends"), action: onAdd))
    if let onRemove {
      items.append(makeActionTile(symbol: "minus", label: tr("group.removeMembers"), action: onRemove))
    }
    var index = 0
    while index < items.count {
      let row = UIStackView()
      row.axis = .horizontal
      row.distribution = .fillEqually
      row.alignment = .top
      row.spacing = 8
      for col in 0..<columns {
        if index + col < items.count {
          row.addArrangedSubview(items[index + col])
        } else {
          row.addArrangedSubview(UIView())
        }
      }
      grid.addArrangedSubview(row)
      index += columns
    }
  }

  private func makeMemberTile(name: String, url: URL?) -> UIView {
    let image = UIImageView()
    image.contentMode = .scaleAspectFill
    image.clipsToBounds = true
    image.layer.cornerRadius = 8
    image.backgroundColor = .secondarySystemFill
    image.tintColor = AppColor.accent
    image.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      image.widthAnchor.constraint(equalToConstant: 46),
      image.heightAnchor.constraint(equalToConstant: 46),
    ])
    if let url {
      image.kf.setImage(
        with: url,
        placeholder: UIImage(systemName: "person.circle.fill"))
    } else {
      image.image = UIImage(systemName: "person.circle.fill")
    }

    let label = UILabel()
    label.text = name
    label.font = .preferredFont(forTextStyle: .caption2)
    label.textColor = .secondaryLabel
    label.textAlignment = .center
    label.lineBreakMode = .byTruncatingTail

    let stack = UIStackView(arrangedSubviews: [image, label])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 4
    return stack
  }

  private func makeActionTile(symbol: String, label: String, action: @escaping () -> Void) -> UIView {
    let button = UIButton(type: .system)
    button.setImage(
      UIImage(
        systemName: symbol,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)),
      for: .normal)
    button.tintColor = .secondaryLabel
    button.backgroundColor = .secondarySystemBackground
    button.layer.cornerRadius = 8
    button.layer.borderWidth = 1
    button.layer.borderColor = UIColor.separator.cgColor
    button.accessibilityLabel = label
    button.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 46),
      button.heightAnchor.constraint(equalToConstant: 46),
    ])
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)

    let spacer = UILabel()
    spacer.text = " "
    spacer.font = .preferredFont(forTextStyle: .caption2)

    let stack = UIStackView(arrangedSubviews: [button, spacer])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 4
    return stack
  }
}

private final class GroupInvitePickerController: UITableViewController {
  private let store: StratChatStore
  private let chat: ConversationItem
  private let friends: [UserProfile]
  private var selected = Set<String>()

  init(store: StratChatStore, chat: ConversationItem) {
    self.store = store
    self.chat = chat
    self.friends = GroupViewModel(store, chat: chat).available
    super.init(style: .insetGrouped)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.inviteFriends")
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      title: tr("ui.done"), primaryAction: UIAction { [weak self] _ in self?.submit() })
    navigationItem.rightBarButtonItem?.isEnabled = false
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    friends.count
  }

  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    let cell = AvatarCell(style: .default, reuseIdentifier: nil)
    let friend = friends[path.row]
    var content = cell.defaultContentConfiguration()
    content.text = friend.label
    content.image = UIImage(systemName: "person.circle.fill")
    cell.accessoryType = selected.contains(friend.user_id) ? .checkmark : .none
    cell.configure(content, avatar: store.avatarURL(friend.avatar_url)) { [weak self] image in
      self?.present(MessagePreviewController(image: image), animated: true)
    }
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    let id = friends[path.row].user_id
    if !selected.insert(id).inserted { selected.remove(id) }
    navigationItem.rightBarButtonItem?.isEnabled = !selected.isEmpty
    tableView.reloadRows(at: [path], with: .none)
  }

  private func submit() {
    navigationItem.rightBarButtonItem?.isEnabled = false
    GroupViewModel(store, chat: chat).submit(title: "", ids: selected) { [weak self] ok in
      guard let self else { return }
      navigationItem.rightBarButtonItem?.isEnabled = !selected.isEmpty
      if ok { navigationController?.popViewController(animated: true) }
    }
  }
}

private final class GroupRemoveMemberPickerController: UITableViewController {
  private let store: StratChatStore
  private let chat: ConversationItem
  private let members: [ConversationMemberItem]
  private var selected = Set<String>()

  init(store: StratChatStore, chat: ConversationItem) {
    self.store = store
    self.chat = chat
    self.members = GroupViewModel(store, chat: chat).removableMembers
    super.init(style: .insetGrouped)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("group.removeMembers")
    let button = UIBarButtonItem(
      title: tr("group.remove"), primaryAction: UIAction { [weak self] _ in self?.confirmRemove() })
    button.tintColor = .systemRed
    button.isEnabled = false
    navigationItem.rightBarButtonItem = button
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    members.count
  }

  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    let cell = AvatarCell(style: .default, reuseIdentifier: nil)
    let member = members[path.row]
    var content = cell.defaultContentConfiguration()
    content.text = member.display_name ?? tr("ui.member")
    content.image = UIImage(systemName: "person.circle.fill")
    cell.accessoryType = selected.contains(member.principal_id) ? .checkmark : .none
    cell.configure(content, avatar: store.avatarURL(member.avatar_url)) { [weak self] image in
      self?.present(MessagePreviewController(image: image), animated: true)
    }
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    let id = members[path.row].principal_id
    if !selected.insert(id).inserted { selected.remove(id) }
    navigationItem.rightBarButtonItem?.isEnabled = !selected.isEmpty
    tableView.reloadRows(at: [path], with: .none)
  }

  private func confirmRemove() {
    guard !selected.isEmpty else { return }
    let ids = selected
    confirm(
      tr("group.removeConfirm", String(ids.count)),
      action: tr("group.remove"),
      destructive: true
    ) { [weak self] in
      guard let self else { return }
      withLoading(tr("common.saving")) { [weak self] done in
        guard let self else { return done(false) }
        GroupViewModel(store, chat: chat).removeMembers(ids, completed: done)
      } completion: { [weak self] ok in
        if ok { self?.navigationController?.popViewController(animated: true) }
      }
    }
  }
}
