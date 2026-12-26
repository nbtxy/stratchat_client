import StratChatAppleShared
import UIKit

final class FriendRequestsViewController: ListController {
  private lazy var model = ContactsViewModel(store)
  private var incoming = [FriendRecord]()
  private var outgoing = [FriendRecord]()
  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.friendRequests")
    navigationItem.largeTitleDisplayMode = .never
  }

  override func render() {
    incoming = model.friends.incoming
    outgoing = model.friends.outgoing
    let footer = UILabel()
    footer.frame.size.height = 60
    footer.textAlignment = .center
    footer.textColor = .secondaryLabel
    footer.font = .preferredFont(forTextStyle: .subheadline)
    footer.text = tr("ui.noFriendRequests")
    tableView.tableFooterView =
      incoming.isEmpty && outgoing.isEmpty ? footer : nil
    super.render()
  }

  override func numberOfSections(in tableView: UITableView) -> Int { 2 }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    [incoming.count, outgoing.count][section]
  }
  override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String?
  {
    guard self.tableView(tableView, numberOfRowsInSection: section) > 0 else { return nil }
    return [tr("ui.friendRequests"), tr("ui.sentRequests")][section]
  }
  override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell
  {
    let item = path.section == 0 ? incoming[path.row] : outgoing[path.row]
    let detail = path.section == 0 ? item.note ?? item.user.email ?? tr("ui.reviewRequest") : tr("ui.tapToWithdrawRequest")
    return row(
      item.user.label, detail, icon: "person.circle.fill", avatar: item.user.avatar_url,
      accessory: .disclosureIndicator)
  }
  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    switch path.section {
    case 0:
      let f = incoming[path.row]
      let dialog = UIAlertController(
        title: f.user.label,
        message: [f.user.email, f.note].compactMap { $0 }.joined(separator: "\n"),
        preferredStyle: .alert)
      dialog.addAction(
        UIAlertAction(title: tr("ui.accept"), style: .default) { [weak self] _ in
          self?.model.accept(f.id)
        })
      dialog.addAction(
        UIAlertAction(title: tr("ui.decline"), style: .destructive) { [weak self] _ in
          self?.model.reject(f.id)
        })
      dialog.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
      present(dialog, animated: true)
    default:
      let user = outgoing[path.row].user
      confirm(user.label, action: tr("ui.withdrawRequest")) { [weak self] in self?.model.remove(user.user_id) }
    }
  }
}
