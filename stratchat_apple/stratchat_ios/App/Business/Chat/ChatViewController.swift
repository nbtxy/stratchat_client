import SafariServices
import StratChatAppleShared
import UIKit

final class ChatViewController: UIViewController, StoreScreen, UITableViewDataSource,
  UITableViewDelegate, UITextViewDelegate
{
  let store: StratChatStore
  let id: String
  private let router: Router
  private lazy var model = ChatViewModel(store, id: id)
  private var chat: ConversationItem? { model.conversation }
  private let table = UITableView()
  private let mentionTable = UITableView()
  private var mentionHeight: NSLayoutConstraint!
  private var activeMention: ActiveMention?
  private var mentionCandidates: [MentionTarget] = []
  private let input = UITextView()
  private let send = UIButton(type: .system)
  private let replyLabel = UIButton(type: .system)
  private lazy var media = ChatMediaController(self)
  private var displayedUser: UserProfile?
  private var displayedMembers: [ConversationMemberItem]?
  private var messages = [ChatMessageItem]()
  private var reply: ChatMessageItem?
  private weak var actionMenu: MessageActionMenu?
  private var inputHeight: NSLayoutConstraint!
  private var keepBottom = true
  private var lastHeight: CGFloat = 0
  init(_ env: AppEnvironment, router: Router, id: String) {
    self.store = env.store
    self.router = router
    self.id = id
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.largeTitleDisplayMode = .never
    view.backgroundColor = .systemBackground
    table.register(MessageCell.self, forCellReuseIdentifier: "message")
    table.separatorStyle = .none
    table.estimatedRowHeight = 84
    table.dataSource = self
    table.delegate = self
    table.keyboardDismissMode = .interactive
    mentionTable.register(UITableViewCell.self, forCellReuseIdentifier: "mention")
    mentionTable.dataSource = self
    mentionTable.delegate = self
    mentionTable.isHidden = true
    mentionTable.layer.cornerRadius = 12
    mentionTable.layer.borderWidth = 1
    mentionTable.layer.borderColor = UIColor.separator.cgColor
    mentionTable.backgroundColor = .secondarySystemBackground
    mentionTable.rowHeight = 44
    mentionHeight = mentionTable.heightAnchor.constraint(equalToConstant: 0)
    mentionHeight.isActive = true
    table.refreshControl = UIRefreshControl()
    table.refreshControl?.addAction(
      UIAction { [weak self] _ in
        self?.model.loadOlder()
        self?.table.refreshControl?.endRefreshing()
      }, for: .valueChanged)
    let add = UIButton(type: .system)
    add.setImage(
      UIImage(
        systemName: "plus.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24)),
      for: .normal)
    add.accessibilityLabel = tr("ui.sendAPhotoOrFile")
    add.addAction(UIAction { [weak self] _ in self?.media.pickFile() }, for: .touchUpInside)
    send.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
    input.text = model.draft
    input.delegate = self
    input.font = .preferredFont(forTextStyle: .body)
    input.adjustsFontForContentSizeCategory = true
    input.accessibilityLabel = tr("ui.typeAMessage")
    input.layer.cornerRadius = 18
    input.backgroundColor = .secondarySystemBackground
    input.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
    inputHeight = input.heightAnchor.constraint(equalToConstant: 42)
    inputHeight.isActive = true
    let row = UIStackView(arrangedSubviews: [add, input, send])
    row.spacing = 6
    row.alignment = .bottom
    for button in [add, send] {
      button.widthAnchor.constraint(equalToConstant: 44).isActive = true
      button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }
    replyLabel.isHidden = true
    replyLabel.contentHorizontalAlignment = .leading
    replyLabel.titleLabel?.lineBreakMode = .byTruncatingTail
    replyLabel.addAction(UIAction { [weak self] _ in self?.setReply(nil) }, for: .touchUpInside)
    let composer = UIStackView(arrangedSubviews: [mentionTable, replyLabel, row])
    composer.axis = .vertical
    composer.spacing = 6
    for child in [table, composer] {
      view.addSubview(child)
      child.translatesAutoresizingMaskIntoConstraints = false
    }
    let guide = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      table.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
      table.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
      table.topAnchor.constraint(equalTo: guide.topAnchor),
      table.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -8),
      composer.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 8),
      composer.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -8),
      composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
    ])
    media.onPlaybackChange = { [weak self] key in
      guard let self else { return }
      for case let cell as MessageCell in table.visibleCells { cell.updatePlayback(key) }
    }
    media.onRecordingChange = { [weak self] in self?.updateSend() }
    updateSend()
    render()
  }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    render()
  }
  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    actionMenu?.removeFromSuperview()
    media.cancelRecording()
    media.stopPlayback()
  }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    resizeInput()
    if lastHeight != table.bounds.height {
      lastHeight = table.bounds.height
      if keepBottom { bottom() }
    }
  }
  private func resizeInput() {
    guard input.bounds.width > 0 else { return }
    let height = input.sizeThatFits(
      CGSize(width: input.bounds.width, height: .greatestFiniteMagnitude)
    ).height
    inputHeight.constant = min(126, max(42, ceil(height)))
    input.isScrollEnabled = height > 126
  }
  func textViewDidChange(_ textView: UITextView) {
    model.draft = input.text
    updateSend()
    resizeInput()
    updateMentions()
  }
  func textViewDidChangeSelection(_ textView: UITextView) {
    updateMentions()
  }
  private func updateMentions() {
    guard chat?.type == "group" else {
      hideMentions()
      return
    }
    let cursor = input.selectedRange.location
    guard
      let active = MentionHelper.activeQuery(in: input.text ?? "", cursorUTF16: cursor)
    else {
      hideMentions()
      return
    }
    let list = MentionHelper.candidates(
      query: active.query,
      members: chat?.members ?? [],
      currentUserId: store.snapshot.user?.user_id
    )
    guard !list.isEmpty else {
      hideMentions()
      return
    }
    activeMention = active
    mentionCandidates = list
    mentionHeight.constant = min(176, CGFloat(list.count) * 44)
    mentionTable.isHidden = false
    mentionTable.reloadData()
  }
  private func hideMentions() {
    activeMention = nil
    mentionCandidates = []
    mentionHeight.constant = 0
    mentionTable.isHidden = true
  }
  private func updateSend() {
    let recording = media.recording
    let empty = input.text.trimmed.isEmpty
    input.isEditable = !recording
    send.accessibilityLabel = recording ? tr("ui.stopRecording") : empty ? tr("ui.recordVoiceMessage") : tr("ui.send")
    send.tintColor = recording ? .systemRed : AppColor.accent
    send.setImage(
      UIImage(
        systemName: recording ? "stop.circle.fill" : empty ? "mic.fill" : "arrow.up.circle.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 26)), for: .normal)
  }
  private func submit() {
    let text = input.text.trimmed
    guard !text.isEmpty else {
      media.toggleRecording()
      return
    }
    model.send(text, replyingTo: reply)
    input.text = ""
    textViewDidChange(input)
    setReply(nil)
    keepBottom = true
  }
  private func setReply(_ item: ChatMessageItem?) {
    reply = item
    replyLabel.isHidden = item == nil
    replyLabel.setTitle(item.map { tr("ui.reply") + $0.quoteSummary }, for: .normal)
    if item != nil { input.becomeFirstResponder() }
  }
  func render() {
    let chat = chat
    title = chat?.displayTitle(currentUserId: store.snapshot.user?.user_id) ?? tr("ui.chat")
    var actions = [
      UIAction(title: tr("ui.syncAgain"), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
        guard let self else { return }
        store.openConversation(id)
      }
    ]
    if let chat {
      if chat.type == "group" {
        actions.insert(
          UIAction(
            title: tr("ui.membersInvitesArg", String(describing: chat.members?.count ?? 0)),
            image: UIImage(systemName: "person.2")
          ) { [weak self] _ in
            guard let self else { return }
            router.push(.group(conversationID: id))
          }, at: 0)
      }
      actions.append(
        UIAction(title: tr("ui.removeChat3"), attributes: .destructive) { [weak self] _ in
          self?.confirm(tr("ui.removeFromChatList"), action: tr("ui.remove"), destructive: true) {
            self?.store.removeFromInbox(chat)
          }
        })
    }
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: actions))
    navigationItem.rightBarButtonItem?.accessibilityLabel = tr("ui.chatOptions")
    guard let next = model.messages else { return }
    let user = store.snapshot.user
    guard next != messages || displayedUser != user || displayedMembers != chat?.members else {
      return
    }
    displayedUser = user
    displayedMembers = chat?.members
    let first = table.indexPathsForVisibleRows?.first
    let anchor = first.map {
      (messages[$0.row].id, table.rectForRow(at: $0).minY - table.contentOffset.y)
    }
    let scroll =
      messages.isEmpty || (keepBottom && messages.first?.id == next.first?.id)
      || (messages.last?.id != next.last?.id
        && next.last?.sender_id == store.snapshot.user?.user_id)
    actionMenu?.removeFromSuperview()
    messages = next
    table.reloadData()
    table.layoutIfNeeded()
    if scroll {
      bottom()
    } else if let (key, offset) = anchor, let index = messages.firstIndex(where: { $0.id == key }) {
      table.contentOffset.y = table.rectForRow(at: IndexPath(row: index, section: 0)).minY - offset
    }
  }
  private func bottom() {
    guard !messages.isEmpty else { return }
    table.scrollToRow(
      at: IndexPath(row: messages.count - 1, section: 0), at: .bottom, animated: false)
  }
  func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    if tableView === mentionTable {
      tableView.deselectRow(at: path, animated: true)
      guard let active = activeMention, path.row < mentionCandidates.count else { return }
      let target = mentionCandidates[path.row]
      let result = MentionHelper.insert(target, into: input.text ?? "", replacing: active)
      input.text = result.text
      input.selectedRange = NSRange(location: result.cursorUTF16, length: 0)
      model.draft = result.text
      updateSend()
      resizeInput()
      hideMentions()
      return
    }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    if scrollView.isDragging || scrollView.isDecelerating {
      keepBottom =
        scrollView.contentSize.height - scrollView.bounds.height - scrollView.contentOffset.y < 55
    }
  }
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    if tableView === mentionTable { return mentionCandidates.count }
    return messages.count
  }
  func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
    if tableView === mentionTable {
      let cell = tableView.dequeueReusableCell(withIdentifier: "mention", for: path)
      let target = mentionCandidates[path.row]
      var cfg = cell.defaultContentConfiguration()
      cfg.text = target.isAll ? "@ \(target.displayName)" : target.displayName
      cfg.image = UIImage(systemName: target.isAll ? "at.circle.fill" : "person.circle.fill")
      cfg.imageProperties.tintColor = target.isAll ? AppColor.accent : .secondaryLabel
      cell.contentConfiguration = cfg
      cell.backgroundColor = .clear
      return cell
    }
    let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: path) as! MessageCell
    let m = messages[path.row]
    let mine = m.sender_id == displayedUser?.user_id
    let member = mine ? nil : displayedMembers?.first { $0.principal_id == m.sender_id }
    let name = mine ? displayedUser?.display_name ?? tr("ui.me") : member?.display_name ?? tr("ui.member")
    cell.configure(
      m, mine: mine, name: name, showName: !mine && chat?.type == "group",
      avatarURL: store.avatarURL(mine ? displayedUser?.avatar_url : member?.avatar_url),
      members: chat?.type == "group" ? (displayedMembers ?? []) : [])
    cell.updatePlayback(media.playingKey)
    cell.onPhoto = { [weak self] image in
      self?.present(MessagePreviewController(image: image), animated: true)
    }
    cell.onRead = { [weak self] text in
      self?.present(MessagePreviewController(text: text), animated: true)
    }
    cell.onOpen = { [weak self] in self?.open($0) }
    cell.onRetry = { [weak self] item in
      guard let self else { return }
      let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
      sheet.addAction(
        UIAlertAction(title: tr("message.resend"), style: .default) { [weak self] _ in
          self?.model.retry(item)
        })
      sheet.addAction(
        UIAlertAction(title: tr("message.delete"), style: .destructive) { [weak self] _ in
          self?.model.deleteFailed(item)
        })
      sheet.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
      sheet.popoverPresentationController?.sourceView = cell
      present(sheet, animated: true)
    }
    cell.onQuote = { [weak self] in self?.locate($0) }
    cell.onLongPress = { [weak self] item, bubble, point in
      self?.showActions(for: item, bubble: bubble, point: point)
    }
    return cell
  }
  func tableView(
    _ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath
  ) {
    (cell as? MessageCell)?.loadPreview(from: media.assets)
  }

  func tableView(
    _ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath
  ) {
    (cell as? MessageCell)?.cancelPreview()
  }

  private func showActions(for item: ChatMessageItem, bubble: UIView, point: CGPoint) {
    actionMenu?.removeFromSuperview()
    let interaction = MessageInteraction(item)
    if case .notice = interaction { return }
    let title: String
    switch interaction {
    case .text: title = tr("ui.copy")
    case .link: title = tr("ui.copyLink")
    case .audio(let file): title = media.playingKey == file.key ? tr("ui.stopPlayback") : tr("ui.playAudio")
    default: title = tr("ui.preview")
    }
    let menu = MessageActionMenu(
      source: bubble, press: point,
      reply: { [weak self] in self?.setReply(item) },
      secondaryTitle: title,
      secondary: { [weak self] in
        switch interaction {
        case .text, .link: UIPasteboard.general.string = item.content
        default: self?.open(item)
        }
      })
    view.addSubview(menu)
    menu.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      menu.topAnchor.constraint(equalTo: table.topAnchor),
      menu.bottomAnchor.constraint(equalTo: table.bottomAnchor),
      menu.leadingAnchor.constraint(equalTo: table.leadingAnchor),
      menu.trailingAnchor.constraint(equalTo: table.trailingAnchor),
    ])
    actionMenu = menu
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
  }

  private func locate(_ messageID: String) {
    guard let index = messages.firstIndex(where: { $0.message_id == messageID }) else {
      store.notice = tr("ui.pullDownToLoadEarlierMessages")
      return
    }
    keepBottom = false
    let path = IndexPath(row: index, section: 0)
    table.scrollToRow(at: path, at: .middle, animated: false)
    table.layoutIfNeeded()
    (table.cellForRow(at: path) as? MessageCell)?.highlightBubble()
  }

  private func open(_ item: ChatMessageItem) {
    input.resignFirstResponder()
    let interaction = MessageInteraction(item)
    switch interaction {
    case .link(let url): present(SFSafariViewController(url: url), animated: true)
    case .text, .notice: break
    default: media.preview(interaction)
    }
  }

  func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    input.resignFirstResponder()
  }
}
