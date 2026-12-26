import Observation
import StratChatAppleShared
import UIKit

final class RootViewController: UIViewController {
  private let environment: AppEnvironment
  private var store: StratChatStore { environment.store }
  private var current: UIViewController?
  private var phase: RootRoute?
  private var renderedLanguage: AppLanguage?
  init(environment: AppEnvironment) {
    self.environment = environment
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    observe()
  }

  private func observe() {
    withObservationTracking {
      _ = (
        store.snapshot, store.localMessages, store.navigation, store.friendQuery, store.lastError, store.notice,
        store.isBusy, store.sendingOTP, store.otpCooldown, store.devOtpHint, store.effectiveLanguage, store.language
      )
    } onChange: { [weak self] in
      Task { @MainActor in self?.observe() }
    }
    let next = WorkspaceViewModel(store).root
    if next != phase || renderedLanguage != store.effectiveLanguage {
      renderedLanguage = store.effectiveLanguage
      phase = next
      install(AppRouteRegister.root(next, environment: environment))
    }
    if let workspace = current as? WorkspaceNavigationController {
      workspace.render()
    } else {
      ((current as? UINavigationController)?.topViewController as? StoreScreen)?.render()
    }
    if let text = store.lastError ?? store.notice {
      store.clearError()
      let banner = UILabel()
      banner.text = text
      banner.textAlignment = .center
      banner.numberOfLines = 0
      banner.font = .preferredFont(forTextStyle: .subheadline)
      banner.backgroundColor = .label
      banner.textColor = .systemBackground
      banner.layer.cornerRadius = 14
      banner.clipsToBounds = true
      banner.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(banner)
      NSLayoutConstraint.activate([
        banner.leadingAnchor.constraint(
          equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
        banner.trailingAnchor.constraint(
          equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        banner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
        banner.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
      ])
      UIAccessibility.post(notification: .announcement, argument: text)
      // Keep the label accessible until the fade actually begins.
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        UIView.animate(withDuration: 0.2, animations: { banner.alpha = 0 }) { _ in
          banner.removeFromSuperview()
        }
      }
    }
  }

  private func install(_ page: UIViewController) {
    current?.dismiss(animated: false)
    current?.willMove(toParent: nil)
    current?.view.removeFromSuperview()
    current?.removeFromParent()
    addChild(page)
    page.view.frame = view.bounds
    page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(page.view)
    page.didMove(toParent: self)
    current = page
  }
}
