#if DEBUG
  import UIKit
  import StratChatAppleShared

  extension UIViewController {
    func serverSettings(_ store: StratChatStore) {
      let dialog = UIAlertController(
        title: tr("ui.debugServer"), message: tr("ui.switchingServersWillSignYouOut"), preferredStyle: .alert)
      dialog.addTextField { field in
        field.text = store.apiBaseURL
        field.keyboardType = .URL
        field.autocapitalizationType = .none
      }
      for (name, url) in [
        (tr("ui.localDevelopment"), StratChatServerConfig.localURL), (tr("ui.production"), StratChatServerConfig.productionURL),
      ] {
        dialog.addAction(
          UIAlertAction(title: name, style: .default) { _ in store.switchServerURL(url) })
      }
      dialog.addAction(
        UIAlertAction(title: tr("ui.useThisUrl"), style: .default) { [weak dialog] _ in
          guard let raw = dialog?.textFields?.first?.text?.trimmed, let url = URL(string: raw),
            ["https", "http"].contains(url.scheme), url.host != nil
          else {
            store.notice = tr("ui.invalidServerUrl2")
            return
          }
          store.switchServerURL(raw)
        })
      dialog.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
      present(dialog, animated: true)
    }
  }
  extension LoginViewController {
    func showServerSettings() { serverSettings(store) }
  }
#endif
