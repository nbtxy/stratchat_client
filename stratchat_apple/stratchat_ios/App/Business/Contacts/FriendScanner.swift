import StratChatAppleShared
import UIKit
import VisionKit

@MainActor
final class FriendScanner: NSObject, DataScannerViewControllerDelegate {
  private weak var host: ListController?

  private init(host: ListController) {
    self.host = host
  }

  static func button(for host: ListController) -> UIBarButtonItem {
    let scanner = FriendScanner(host: host)
    let button = UIBarButtonItem(
      image: UIImage(systemName: "qrcode.viewfinder"),
      primaryAction: UIAction(title: tr("ui.scan")) { _ in scanner.scan() })
    button.accessibilityLabel = tr("ui.scanQrCode")
    return button
  }

  private func scan() {
    guard let host else { return }
    host.view.endEditing(true)
    guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
      host.store.notice = tr("ui.cameraUnavailableEnterYourFriendsEmail")
      return
    }
    let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
    scanner.delegate = self
    host.present(scanner, animated: true) { [weak self] in
      do { try scanner.startScanning() } catch {
        scanner.dismiss(animated: true)
        self?.host?.store.notice = tr("ui.cannotOpenCamera")
      }
    }
  }
  func dataScanner(
    _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
    allItems: [RecognizedItem]
  ) {
    guard !dataScanner.isBeingDismissed, case .barcode(let code) = addedItems.first,
      let raw = code.payloadStringValue, let url = URL(string: raw)
    else { return }
    dataScanner.stopScanning()
    dataScanner.dismiss(animated: true) { [weak self] in self?.host?.store.handleUniversalLink(url) }
  }
}
