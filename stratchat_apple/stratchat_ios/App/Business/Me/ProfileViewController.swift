import PhotosUI
import StratChatAppleShared
import UIKit

final class ProfileViewController: UIViewController, PHPickerViewControllerDelegate {
  private let store: StratChatStore
  private let name = UITextField.field(tr("ui.nickname"))
  private let photo = UIImageView()
  private let change = UIButton(configuration: .tinted())
  private let remove = UIButton(configuration: .plain())
  private var avatar = ProfileAvatar.unchanged
  private var busy = false {
    didSet {
      name.isEnabled = !busy
      change.isEnabled = !busy
      remove.isEnabled = !busy
      updateSaveButton()
    }
  }

  private let router: Router
  init(_ store: StratChatStore, router: Router) {
    self.router = router
    self.store = store
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }

  @objc private func previewPhoto() {
    guard let image = photo.image, !image.isSymbolImage else { return }
    present(MessagePreviewController(image: image), animated: true)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = tr("ui.editProfile")
    navigationItem.largeTitleDisplayMode = .never
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      title: tr("ui.save"), style: .done, target: self, action: #selector(save))
    view.backgroundColor = .systemBackground
    let user = store.snapshot.user
    photo.image = UIImage(systemName: "person.crop.circle.fill")
    photo.tintColor = AppColor.accent
    photo.contentMode = .scaleAspectFill
    photo.layer.cornerRadius = 48
    photo.clipsToBounds = true
    photo.isAccessibilityElement = true
    photo.accessibilityLabel = tr("ui.profilePhoto")
    photo.isUserInteractionEnabled = true
    photo.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(previewPhoto)))
    if let url = store.avatarURL(user?.avatar_url) {
      Task { [weak self] in
        guard let image = await AvatarImages.load(url), let self, case .unchanged = avatar else {
          return
        }
        photo.image = image
      }
    }
    change.setTitle(tr("ui.changePhoto"), for: .normal)
    change.addTarget(self, action: #selector(pick), for: .touchUpInside)
    remove.setTitle(tr("ui.removePhoto"), for: .normal)
    remove.isHidden = user?.avatar_url == nil
    remove.addAction(
      UIAction { [weak self] _ in
        self?.avatar = .remove
        self?.photo.image = UIImage(systemName: "person.crop.circle.fill")
        self?.remove.isHidden = true
      }, for: .touchUpInside)
    let actions = UIStackView(arrangedSubviews: [change, remove])
    actions.spacing = 12
    let label = UILabel()
    label.text = tr("ui.nickname")
    label.font = .preferredFont(forTextStyle: .headline)
    name.text = user?.display_name
    name.returnKeyType = .done
    name.addTarget(self, action: #selector(updateSaveButton), for: .editingChanged)
    name.addTarget(self, action: #selector(save), for: .editingDidEndOnExit)
    updateSaveButton()
    let form = UIStackView(arrangedSubviews: [photo, actions, label, name])
    form.axis = .vertical
    form.alignment = .center
    form.spacing = 12
    form.setCustomSpacing(28, after: actions)
    let scroll = UIScrollView()
    scroll.keyboardDismissMode = .onDrag
    view.addSubview(scroll)
    scroll.addSubview(form)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    form.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      form.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
      form.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
      form.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
      scroll.contentLayoutGuide.widthAnchor.constraint(
        equalTo: scroll.frameLayoutGuide.widthAnchor),
      form.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
      photo.widthAnchor.constraint(equalToConstant: 96),
      photo.heightAnchor.constraint(equalToConstant: 96),
      name.widthAnchor.constraint(equalTo: form.widthAnchor),
      label.widthAnchor.constraint(equalTo: form.widthAnchor),
    ])
  }

  @objc private func updateSaveButton() {
    navigationItem.rightBarButtonItem?.isEnabled = !busy && ProfileViewModel.valid(name.text ?? "")
  }

  @objc private func save() {
    guard navigationItem.rightBarButtonItem?.isEnabled == true, let text = name.text else { return }
    busy = true
    ProfileViewModel(store).save(text, avatar: avatar) { [weak self] ok in
      guard let self else { return }
      busy = false
      if ok, navigationController?.topViewController === self {
        router.pop()
      }
    }
  }

  @objc private func pick() {
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true) { [weak self] in
      guard let self, let provider = results.first?.itemProvider else { return }
      busy = true
      provider.loadDataRepresentation(forTypeIdentifier: "public.image") { [weak self] data, _ in
        Task { @MainActor [weak self] in
          guard let self else { return }
          defer { busy = false }
          guard let data, let image = await ProfileAvatar.decode(data) else {
            store.notice = tr("ui.cannotReadThisImageChooseAnother")
            return
          }
          guard view.window != nil else { return }
          let crop = AvatarCropViewController(image) { [weak self] jpeg in
            self?.avatar = .replace(jpeg)
            self?.photo.image = UIImage(data: jpeg)
            self?.remove.isHidden = false
          }
          present(crop, animated: true)
        }
      }
    }
  }
}
