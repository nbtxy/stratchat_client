import CoreImage.CIFilterBuiltins
import StratChatAppleShared
import UIKit

final class AccountViewController: ListController {
  private var displayedUser: UserProfile?
  private var displayedLanguage: AppLanguage?
  private lazy var model = AccountViewModel(store)
  private var sessions: [LoginSession] { model.sessions }
  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.me2")
    tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    #if DEBUG
      navigationItem.rightBarButtonItem = UIBarButtonItem(
        image: UIImage(systemName: "ladybug"),
        primaryAction: UIAction(title: tr("ui.debug")) { [weak self] _ in
          if let self { serverSettings(store) }
        })
    #endif
    refreshControl?.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
  }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    reload()
  }
  override func render() {
    guard displayedUser != store.snapshot.user || displayedLanguage != store.language else { return }
    displayedUser = store.snapshot.user
    displayedLanguage = store.language
    super.render()
  }
  private func reload() {
    model.reload { [weak self] in self?.refreshSessions() }
  }
  private func refreshSessions() {
    tableView.reloadSections(IndexSet([0, 1]), with: .none)
  }
  override func numberOfSections(in tableView: UITableView) -> Int { 3 }
  override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
    section == 0 ? .leastNormalMagnitude : UITableView.automaticDimension
  }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    [model.feedbackGroupEnabled ? 5 : 4, sessions.count, 1][section]
  }
  override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String?
  { section == 1 ? tr("ui.signedInDevices") : nil }
  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    if path.section == 1 {
      let s = sessions[path.row]
      return row(
        s.device_name ?? s.platform ?? tr("ui.device"),
        (s.is_current ? tr("ui.thisDevice2") : tr("ui.tapToSignOut")) + s.last_seen.chatTime,
        icon: s.platform == "ios" ? "iphone" : "desktopcomputer")
    }
    if path.section == 2 { return row(tr("ui.signOut2"), color: .systemRed) }
    if path.row == 3 {
      let cell = row(tr("ui.language"), store.language.title, icon: "globe", accessory: .disclosureIndicator)
      cell.accessibilityIdentifier = "settings.language"
      return cell
    }
    if path.row == 4 {
      let cell = row(
        tr("settings.feedback"), tr("settings.feedbackSubtitle"),
        icon: "bubble.left.and.exclamationmark.bubble.right", accessory: .disclosureIndicator)
      cell.accessibilityIdentifier = "settings.feedback"
      return cell
    }
    switch path.row {
    case 0:
      let user = store.snapshot.user
      return row(
        user?.label ?? "", user?.email ?? "",
        icon: "person.crop.circle.fill", avatar: user?.avatar_url, accessory: .disclosureIndicator)
    case 1: return row(tr("ui.myQrCodeIncludesEmail"), icon: "qrcode", accessory: .disclosureIndicator)
    default: return row(tr("ui.shareInviteIncludesEmail"), icon: "square.and.arrow.up")
    }
  }
  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    if path.section == 2 {
      confirm(tr("ui.signOutOfThisAccount"), action: tr("ui.signOut2"), destructive: true) { [weak self] in
        self?.store.logout()
      }
    } else if path.section == 1 {
      let session = sessions[path.row]
      guard !session.is_current else { return }
      confirm(tr("ui.signOutThisDevice"), action: tr("ui.signOut"), destructive: true) { [weak self] in
        self?.model.revoke(session) { [weak self] in self?.refreshSessions() }
      }
    } else if path.row == 4 {
      withLoading(tr("settings.feedbackJoining")) { [weak self] done in
        self?.model.joinFeedbackGroup { cid in done(cid != nil) }
      } completion: { _ in }
    } else if path.row == 3 {
      let sheet = UIAlertController(title: tr("ui.language"), message: nil, preferredStyle: .actionSheet)
      for choice in AppLanguage.allCases {
        sheet.addAction(
          UIAlertAction(title: choice.title, style: .default) { [weak self] _ in
            self?.store.language = choice
          })
      }
      sheet.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
      sheet.popoverPresentationController?.sourceView = tableView.cellForRow(at: path)
      present(sheet, animated: true)
    } else if path.row == 0 {
      router.push(.profile)
    } else if let url = store.friendInviteURL {
      if path.row == 2 {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = tableView.cellForRow(at: path)
        present(sheet, animated: true)
      } else if path.row == 1 {
        router.push(.inviteCode(url))
      }
    }
  }
}

enum InviteCodePage {
  @MainActor static func make(_ url: URL, title: String?) -> UIViewController? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(url.absoluteString.utf8)
    guard
      let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
      let cg = CIContext().createCGImage(output, from: output.extent)
    else { return nil }
    let page = UIViewController()
    page.title = title
    page.view.backgroundColor = .white
    let image = UIImageView(image: UIImage(cgImage: cg))
    image.contentMode = .scaleAspectFit
    image.accessibilityLabel = tr("ui.friendInviteQrCode")
    image.isAccessibilityElement = true
    image.translatesAutoresizingMaskIntoConstraints = false
    page.view.addSubview(image)
    let guide = page.view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      image.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
      image.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
      image.widthAnchor.constraint(equalTo: guide.widthAnchor, multiplier: 0.74),
      image.heightAnchor.constraint(equalTo: guide.heightAnchor, multiplier: 0.8),
    ])
    return page
  }
}
