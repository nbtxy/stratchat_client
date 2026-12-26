import StratChatAppleShared
import UIKit

final class LoginViewController: UIViewController, StoreScreen {
  let store: StratChatStore
  private let profile: Bool
  private let first = UITextField.field(tr("ui.emailAddress"))
  private let second = UITextField.field(tr("ui.6DigitCode"))
  private let code = UIButton(configuration: .tinted())
  private let submit = UIButton(configuration: .filled())
  private let hint = UILabel()
  init(_ store: StratChatStore, profile: Bool) {
    self.store = store
    self.profile = profile
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    #if DEBUG
      navigationItem.rightBarButtonItem = UIBarButtonItem(
        image: UIImage(systemName: "ladybug"),
        primaryAction: UIAction(title: tr("ui.debug")) { [weak self] _ in self?.showServerSettings() })
    #endif
    let title = UILabel()
    title.font = .preferredFont(forTextStyle: .largeTitle)
    title.text = profile ? tr("ui.chooseANickname") : "StratChat"
    let detail = UILabel()
    detail.text = profile ? store.snapshot.user?.email : tr("ui.signInWithACodeSent")
    detail.textColor = .secondaryLabel
    hint.textColor = .secondaryLabel
    hint.numberOfLines = 0
    if profile {
      first.placeholder = tr("ui.nickname")
      first.accessibilityLabel = first.placeholder
      navigationItem.leftBarButtonItem = UIBarButtonItem(
        title: tr("ui.signOut"), primaryAction: UIAction { [weak self] _ in self?.store.logout() })
    } else {
      first.keyboardType = .emailAddress
      first.textContentType = .emailAddress
      second.keyboardType = .numberPad
      second.textContentType = .oneTimeCode
    }
    first.addAction(UIAction { [weak self] _ in
      guard let self, !profile else { return }
      second.text = nil
      hint.text = nil
      updateSendButton()
    }, for: .editingChanged)
    code.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        LoginViewModel(store).sendCode(first.text ?? "") { [weak self] in
          self?.hint.text = tr("ui.codeSent")
          self?.second.becomeFirstResponder()
        }
      }, for: .touchUpInside)
    submit.setTitle(profile ? tr("ui.saveAndContinue") : tr("ui.signIn"), for: .normal)
    submit.heightAnchor.constraint(equalToConstant: 50).isActive = true
    submit.configuration?.cornerStyle = .large
    submit.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        let a = first.text?.trimmed ?? ""
        let b = second.text?.trimmed ?? ""
        if profile {
          ProfileViewModel(store).save(a)
        } else {
          LoginViewModel(store).verify(email: a, code: b)
        }
      }, for: .touchUpInside)
    let codeRow = UIStackView(arrangedSubviews: [second, code])
    codeRow.spacing = 8
    code.setContentHuggingPriority(.required, for: .horizontal)
    code.setContentCompressionResistancePriority(.required, for: .horizontal)
    codeRow.isHidden = profile
    let form = UIStackView(arrangedSubviews: [title, detail, first, codeRow, submit, hint])
    form.axis = .vertical
    form.spacing = 16
    form.setCustomSpacing(32, after: detail)
    let scroll = UIScrollView()
    scroll.keyboardDismissMode = .interactive
    view.addSubview(scroll)
    scroll.addSubview(form)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    form.translatesAutoresizingMaskIntoConstraints = false
    let width = form.widthAnchor.constraint(
      equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
    width.priority = .defaultHigh
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      form.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 48),
      form.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
      form.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
      scroll.contentLayoutGuide.widthAnchor.constraint(
        equalTo: scroll.frameLayoutGuide.widthAnchor),
      form.widthAnchor.constraint(lessThanOrEqualToConstant: 440), width,
    ])
    render()
  }
  private func updateSendButton() {
    let email = first.text ?? ""
    first.isEnabled = !store.sendingOTP
    code.setTitle(store.otpCooldown.title(email, sending: store.sendingOTP), for: .normal)
    code.isEnabled = !store.isBusy && !store.sendingOTP && store.otpCooldown.remaining(email) == 0
  }

  func render() {
    updateSendButton()
    submit.isEnabled = !store.isBusy && !store.sendingOTP
    #if DEBUG
      if let value = store.devOtpHint { hint.text = tr("ui.testCode") + value }
    #endif
  }
}
