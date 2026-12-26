import StratChatAppleShared
import UIKit

/// Full-screen viewer shared by avatars, image attachments and enlarged messages.
final class MessagePreviewController: UIViewController, UIScrollViewDelegate {
  private let scroll = UIScrollView()
  private let photo = UIImageView()
  private let text: String?
  private var lastSize = CGSize.zero

  init(image: UIImage) {
    text = nil
    super.init(nibName: nil, bundle: nil)
    photo.image = image
    modalPresentationStyle = .fullScreen
    modalTransitionStyle = .crossDissolve
  }

  init(text: String) {
    self.text = text
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
    modalTransitionStyle = .crossDissolve
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    let close = UIButton(type: .system)
    close.setImage(
      UIImage(
        systemName: "xmark.circle.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 26)), for: .normal)
    close.accessibilityLabel = tr("ui.closePreview")
    close.tintColor = text == nil ? .white : .label
    close.addAction(UIAction { [weak self] _ in self?.closeViewer() }, for: .touchUpInside)
    let guide = view.safeAreaLayoutGuide
    if let text {
      view.backgroundColor = .systemBackground
      let reader = UITextView()
      reader.isEditable = false
      reader.dataDetectorTypes = [.link, .phoneNumber]
      reader.font = .preferredFont(forTextStyle: .title2)
      reader.adjustsFontForContentSizeCategory = true
      reader.text = text
      reader.textContainerInset = UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
      reader.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(reader)
      NSLayoutConstraint.activate([
        reader.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
        reader.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        reader.topAnchor.constraint(equalTo: guide.topAnchor, constant: 48),
        reader.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
      ])
    } else {
      view.backgroundColor = .black
      scroll.contentInsetAdjustmentBehavior = .never
      scroll.delegate = self
      scroll.showsHorizontalScrollIndicator = false
      scroll.showsVerticalScrollIndicator = false
      scroll.maximumZoomScale = 5
      view.addSubview(scroll)
      scroll.addSubview(photo)
      photo.isAccessibilityElement = true
      photo.accessibilityLabel = tr("ui.imagePreview")
      let single = UITapGestureRecognizer(target: self, action: #selector(closeViewer))
      let double = UITapGestureRecognizer(target: self, action: #selector(zoom(_:)))
      double.numberOfTapsRequired = 2
      single.require(toFail: double)
      scroll.addGestureRecognizer(single)
      scroll.addGestureRecognizer(double)
    }
    view.addSubview(close)
    close.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      close.topAnchor.constraint(equalTo: guide.topAnchor, constant: 4),
      close.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
      close.widthAnchor.constraint(equalToConstant: 44),
      close.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    guard let image = photo.image, lastSize != view.bounds.size else { return }
    lastSize = view.bounds.size
    scroll.frame = view.bounds
    scroll.zoomScale = 1
    let scale = min(lastSize.width / image.size.width, lastSize.height / image.size.height)
    photo.frame = CGRect(
      origin: .zero,
      size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    scroll.contentSize = photo.bounds.size
    scrollViewDidZoom(scroll)
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
  func scrollViewDidZoom(_ scrollView: UIScrollView) {
    let x = max(0, (scroll.bounds.width - photo.frame.width) / 2)
    let y = max(0, (scroll.bounds.height - photo.frame.height) / 2)
    scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
  }
  @objc private func zoom(_ tap: UITapGestureRecognizer) {
    if scroll.zoomScale > 1 {
      scroll.setZoomScale(1, animated: true)
      return
    }
    let point = tap.location(in: photo)
    let w = scroll.bounds.width / 2.5
    let h = scroll.bounds.height / 2.5
    scroll.zoom(
      to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), animated: true)
  }
  @objc private func closeViewer() { dismiss(animated: true) }
}
