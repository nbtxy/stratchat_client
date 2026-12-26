import StratChatAppleShared
import UIKit

final class AvatarCropViewController: UIViewController, UIScrollViewDelegate {
  private let image: CGImage
  private let completion: (Data) -> Void
  private let scroll = UIScrollView()
  private let photo = UIImageView()
  private let overlay = CropOverlay()
  private let bar = UIStackView()
  private let hint = UILabel()
  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  init(_ image: CGImage, completion: @escaping (Data) -> Void) {
    self.image = image
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    scroll.delegate = self
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.clipsToBounds = false
    scroll.showsVerticalScrollIndicator = false
    scroll.showsHorizontalScrollIndicator = false
    scroll.bounces = false
    scroll.bouncesZoom = false
    scroll.accessibilityIdentifier = tr("ui.profilePhotoCropArea")
    photo.image = UIImage(cgImage: image)
    photo.backgroundColor = .white
    photo.frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    scroll.addSubview(photo)
    scroll.contentSize = photo.bounds.size
    view.addSubview(scroll)
    let tap = UITapGestureRecognizer(target: self, action: #selector(zoom(_:)))
    tap.numberOfTapsRequired = 2
    scroll.addGestureRecognizer(tap)
    overlay.isUserInteractionEnabled = false
    overlay.backgroundColor = .clear
    overlay.contentMode = .redraw
    view.addSubview(overlay)

    hint.text = tr("ui.moveAndScalePhoto")
    hint.textColor = .white
    hint.textAlignment = .center
    hint.font = .preferredFont(forTextStyle: .subheadline)
    view.addSubview(hint)
    let cancel = UIButton(
      configuration: .plain(),
      primaryAction: UIAction(title: tr("ui.cancel")) { [weak self] _ in
        self?.dismiss(animated: true)
      })
    let reset = UIButton(
      configuration: .plain(),
      primaryAction: UIAction(title: tr("ui.reset")) { [weak self] _ in
        self?.reset()
      })
    let done = UIButton(
      configuration: .filled(),
      primaryAction: UIAction(title: tr("ui.done")) { [weak self] _ in
        self?.finish()
      })
    cancel.tintColor = .white
    reset.tintColor = .white
    done.tintColor = AppColor.accent
    bar.distribution = .equalCentering
    [cancel, reset, done].forEach { bar.addArrangedSubview($0) }
    view.addSubview(bar)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let safe = view.safeAreaLayoutGuide.layoutFrame
    bar.frame = CGRect(x: safe.minX + 16, y: safe.maxY - 54, width: safe.width - 32, height: 44)
    hint.frame = CGRect(x: safe.minX, y: safe.minY, width: safe.width, height: 44)
    let side = floor(min(safe.width - 32, safe.height - 118))
    guard side > 0 else { return }
    let box = CGRect(
      x: safe.midX - side / 2, y: safe.midY - 6 - side / 2, width: side, height: side)
    overlay.frame = view.bounds
    overlay.box = box
    guard box != scroll.frame else { return }
    let previous = scroll.bounds.width > 0 ? scroll.convert(scroll.bounds, to: photo) : nil
    scroll.frame = box
    let minimum = side / min(photo.bounds.width, photo.bounds.height)
    scroll.maximumZoomScale = max(1, minimum * 6)
    scroll.minimumZoomScale = minimum
    scroll.maximumZoomScale = minimum * 6
    if let previous { scroll.zoom(to: previous, animated: false) } else { reset() }
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

  private func reset() {
    scroll.zoomScale = scroll.minimumZoomScale
    scroll.contentOffset = CGPoint(
      x: max(0, (scroll.contentSize.width - scroll.bounds.width) / 2),
      y: max(0, (scroll.contentSize.height - scroll.bounds.height) / 2))
  }

  @objc private func zoom(_ tap: UITapGestureRecognizer) {
    if scroll.zoomScale > scroll.minimumZoomScale * 1.01 {
      reset()
      return
    }
    let center = tap.location(in: photo)
    let side = scroll.bounds.width / (scroll.minimumZoomScale * 2)
    scroll.zoom(
      to: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side),
      animated: true)
  }

  private func finish() {
    let rect = scroll.convert(scroll.bounds, to: photo)
    guard let jpeg = ProfileAvatar.jpeg(image, selection: rect) else { return }
    completion(jpeg)
    dismiss(animated: true)
  }
}

private final class CropOverlay: UIView {
  var box = CGRect.zero { didSet { if oldValue != box { setNeedsDisplay() } } }

  override func draw(_ rect: CGRect) {
    let shade = UIBezierPath(rect: bounds)
    shade.append(UIBezierPath(rect: box))
    shade.usesEvenOddFillRule = true
    UIColor.black.withAlphaComponent(0.68).setFill()
    shade.fill()
    let grid = UIBezierPath()
    for i in 1...2 {
      let d = box.width * CGFloat(i) / 3
      grid.move(to: CGPoint(x: box.minX + d, y: box.minY))
      grid.addLine(to: CGPoint(x: box.minX + d, y: box.maxY))
      grid.move(to: CGPoint(x: box.minX, y: box.minY + d))
      grid.addLine(to: CGPoint(x: box.maxX, y: box.minY + d))
    }
    UIColor.white.withAlphaComponent(0.45).setStroke()
    grid.lineWidth = 0.5
    grid.stroke()
    UIColor.white.setStroke()
    UIBezierPath(rect: box).stroke()
    let corners = UIBezierPath()
    for x in [box.minX, box.maxX] {
      for y in [box.minY, box.maxY] {
        corners.move(to: CGPoint(x: x + (x == box.minX ? 17 : -17), y: y))
        corners.addLine(to: CGPoint(x: x, y: y))
        corners.addLine(to: CGPoint(x: x, y: y + (y == box.minY ? 17 : -17)))
      }
    }
    corners.lineWidth = 3
    corners.stroke()
  }
}
