import Kingfisher
import StratChatAppleShared
import UIKit

@MainActor protocol StoreScreen: AnyObject { func render() }

extension UIViewController {
  func confirm(
    _ title: String, action: String, destructive: Bool = false, perform: @escaping () -> Void
  ) {
    let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: tr("ui.cancel"), style: .cancel))
    alert.addAction(
      UIAlertAction(title: action, style: destructive ? .destructive : .default) { _ in perform() })
    present(alert, animated: true)
  }

  func withLoading<T>(
    _ title: String = tr("common.loading"),
    work: @escaping (@escaping (T) -> Void) -> Void,
    completion: @escaping (T) -> Void = { _ in }
  ) {
    let overlay = LoadingOverlayController(title: title)
    present(overlay, animated: true) {
      work { result in
        overlay.dismiss(animated: true) {
          completion(result)
        }
      }
    }
  }
}

private final class LoadingOverlayController: UIViewController {
  private let statusText: String

  init(title: String) {
    self.statusText = title
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .overFullScreen
    modalTransitionStyle = .crossDissolve
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor.black.withAlphaComponent(0.18)

    let shadowWrap = UIView()
    shadowWrap.layer.shadowColor = UIColor.black.cgColor
    shadowWrap.layer.shadowOpacity = 0.14
    shadowWrap.layer.shadowRadius = 18
    shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 6)
    shadowWrap.translatesAutoresizingMaskIntoConstraints = false

    let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    card.layer.cornerRadius = 16
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    card.layer.borderWidth = 0.5
    card.layer.borderColor = UIColor.separator.withAlphaComponent(0.4).cgColor
    card.translatesAutoresizingMaskIntoConstraints = false

    let spinner = UIActivityIndicatorView(style: .medium)
    spinner.color = .label
    spinner.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
    spinner.startAnimating()

    let label = UILabel()
    label.text = statusText
    label.font = .preferredFont(forTextStyle: .subheadline)
    label.textColor = .label
    label.textAlignment = .center
    label.numberOfLines = 2

    let stack = UIStackView(arrangedSubviews: [spinner, label])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false

    card.contentView.addSubview(stack)
    shadowWrap.addSubview(card)
    view.addSubview(shadowWrap)

    NSLayoutConstraint.activate([
      shadowWrap.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      shadowWrap.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      shadowWrap.widthAnchor.constraint(greaterThanOrEqualToConstant: 124),
      shadowWrap.widthAnchor.constraint(lessThanOrEqualToConstant: 240),

      card.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
      card.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),
      card.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
      card.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),

      stack.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 22),
      stack.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -20),
      stack.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -24),
    ])
  }
}

extension UITextField {
  static func field(_ placeholder: String) -> UITextField {
    let field = UITextField()
    field.placeholder = placeholder
    field.accessibilityLabel = placeholder
    field.borderStyle = .roundedRect
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.clearButtonMode = .whileEditing
    field.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
    return field
  }
}

class ListController: UITableViewController, StoreScreen {
  let store: StratChatStore
  let router: Router
  init(_ environment: AppEnvironment, _ router: Router, style: UITableView.Style = .insetGrouped) {
    store = environment.store
    self.router = router
    super.init(style: style)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.register(AvatarCell.self, forCellReuseIdentifier: "row")
    tableView.keyboardDismissMode = .onDrag
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 66
    refreshControl = UIRefreshControl()
    refreshControl?.addAction(
      UIAction { [weak self] _ in
        self?.store.refreshAll()
        self?.refreshControl?.endRefreshing()
      }, for: .valueChanged)
  }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    render()
  }
  func render() { tableView.reloadData() }
  func row(
    _ title: String, _ detail: String? = nil, icon: String? = nil, color: UIColor = .label,
    avatar: String? = nil, accessory: UITableViewCell.AccessoryType = .none
  ) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "row") as! AvatarCell
    var config = UIListContentConfiguration.subtitleCell()
    config.text = title
    config.textProperties.color = color
    config.textProperties.font = .preferredFont(forTextStyle: .headline)
    config.secondaryText = detail
    config.secondaryTextProperties.color = .secondaryLabel
    config.secondaryTextProperties.numberOfLines = 2
    config.textToSecondaryTextVerticalPadding = 4
    config.image = icon.flatMap { UIImage(systemName: $0) }
    config.imageProperties.preferredSymbolConfiguration = .init(pointSize: 24)
    config.imageProperties.tintColor = AppColor.accent
    cell.configure(config, avatar: store.avatarURL(avatar)) { [weak self] image in
      self?.present(MessagePreviewController(image: image), animated: true)
    }
    cell.accessibilityIdentifier = nil
    cell.accessoryView = nil
    cell.accessoryType = accessory
    return cell
  }
}

class SearchableListController: ListController, UISearchResultsUpdating, UISearchControllerDelegate {
  private var afterSearch: (() -> Void)?
  let search = UISearchController()
  var query: String { search.searchBar.text?.trimmed ?? "" }

  override func viewDidLoad() {
    super.viewDidLoad()
    search.obscuresBackgroundDuringPresentation = false
    search.hidesNavigationBarDuringPresentation = false
    search.searchBar.autocapitalizationType = .none
    search.searchBar.autocorrectionType = .no
    search.delegate = self
    search.searchResultsUpdater = self
  }

  // Finish dismissing the search presentation before changing the active tab or stack.
  func finishSearch(then action: @escaping () -> Void) {
    guard search.isActive else { return action() }
    afterSearch = action
    search.isActive = false
  }

  func didDismissSearchController(_ searchController: UISearchController) {
    let action = afterSearch
    afterSearch = nil
    action?()
  }

  func updateSearchResults(for searchController: UISearchController) { render() }
}

extension Int64 {
  var chatTime: String {
    let time = Date(timeIntervalSince1970: Double(self) / 1000)
    if Calendar.current.isDateInToday(time) {
      return time.formatted(.dateTime.hour().minute().locale(AppLanguage.locale))
    }
    if Calendar.current.isDateInYesterday(time) { return tr("ui.yesterday") }
    return time.formatted(.dateTime.locale(AppLanguage.locale).month().day())
  }
}

@MainActor
enum AvatarImages {
  static func load(_ url: URL) async -> UIImage? {
    guard !Task.isCancelled else { return nil }
    let result = try? await KingfisherManager.shared.retrieveImage(
      with: url, options: [.backgroundDecode])
    return Task.isCancelled ? nil : result?.image
  }
}

final class AvatarCell: UITableViewCell {
  private var avatarTask: Task<Void, Never>?

  private var avatarButton: UIButton?

  func configure(_ content: UIListContentConfiguration, avatar url: URL?,
                 preview: @escaping (UIImage) -> Void) {
    avatarButton?.removeFromSuperview()
    avatarButton = nil
    avatarTask?.cancel()
    guard let url else {
      contentConfiguration = content
      return
    }
    // Commit the cached avatar and text together, without first showing the placeholder.
    if let image = ImageCache.default.retrieveImageInMemoryCache(forKey: url.cacheKey) {
      show(image, in: content, preview: preview)
      return
    }
    contentConfiguration = content
    avatarTask = Task { [weak self] in
      guard let image = await AvatarImages.load(url), !Task.isCancelled else { return }
      self?.show(image, in: content, preview: preview)
    }
  }

  private func show(_ image: UIImage, in content: UIListContentConfiguration, preview: @escaping (UIImage) -> Void) {
    var config = content
    config.image = image
    config.imageProperties.maximumSize = CGSize(width: 38, height: 38)
    config.imageProperties.cornerRadius = 19
    contentConfiguration = config
    guard let guide = (contentView as? UIListContentView)?.imageLayoutGuide else { return }
    let button = UIButton(type: .custom)
    button.accessibilityLabel = tr("ui.viewAvatar")
    button.addAction(UIAction { _ in preview(image) }, for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(button)
    NSLayoutConstraint.activate([
      button.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
      button.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
      button.widthAnchor.constraint(equalToConstant: 44),
      button.heightAnchor.constraint(equalToConstant: 44),
    ])
    avatarButton = button
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    avatarTask?.cancel()
    avatarTask = nil
  }
}
