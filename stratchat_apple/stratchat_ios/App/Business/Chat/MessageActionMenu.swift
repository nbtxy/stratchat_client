import StratChatAppleShared
import UIKit

/// A non-modal menu inside the message viewport. The composer keeps its first responder.
final class MessageActionMenu: UIControl {
  private let panel = UIStackView()
  private let shape = CAShapeLayer()
  private weak var source: UIView?
  private let press: CGPoint
  private let gap: CGFloat = 10
  private let arrowHeight: CGFloat = 8

  init(
    source: UIView, press: CGPoint, reply: @escaping () -> Void, secondaryTitle: String,
    secondary: @escaping () -> Void
  ) {
    self.source = source
    self.press = press
    super.init(frame: .zero)
    addAction(UIAction { [weak self] _ in self?.removeFromSuperview() }, for: .touchUpInside)
    shape.fillColor = UIColor(white: 0.16, alpha: 1).cgColor
    shape.shadowColor = UIColor.black.cgColor
    shape.shadowRadius = 8
    shape.shadowOpacity = 0.18
    shape.shadowOffset = CGSize(width: 0, height: 3)
    layer.addSublayer(shape)
    panel.alignment = .center
    addSubview(panel)
    addButton(tr("ui.reply3"), action: reply)
    let divider = UIView()
    divider.backgroundColor = UIColor.white.withAlphaComponent(0.25)
    panel.addArrangedSubview(divider)
    divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
    divider.heightAnchor.constraint(equalToConstant: 20).isActive = true
    addButton(secondaryTitle, action: secondary)
  }
  required init?(coder: NSCoder) { fatalError() }

  private func addButton(_ title: String, action: @escaping () -> Void) {
    var config = UIButton.Configuration.plain()
    config.title = title
    config.baseForegroundColor = .white
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
    let button = UIButton(
      configuration: config,
      primaryAction: UIAction(title: title) { [weak self] _ in
        self?.removeFromSuperview()
        action()
      })
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    panel.addArrangedSubview(button)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let source, source.window != nil, !bounds.isEmpty else { return }
    let bubble = source.convert(source.bounds, to: self)
    let visible = bubble.intersection(bounds)
    guard !visible.isNull else {
      removeFromSuperview()
      return
    }
    let inset: CGFloat = 8
    let size = panel.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    let width = min(size.width, bounds.width - 2 * inset)
    let x = min(max(visible.midX - width / 2, inset), bounds.width - width - inset)
    let offset = gap + arrowHeight
    let above = visible.minY - offset - size.height
    let below = visible.maxY + offset
    let fitsAbove = above >= inset
    let fitsBelow = below + size.height <= bounds.height - inset
    // A message taller than the viewport has no free edge. Anchor to the pressed line.
    let touch = source.convert(press, to: self)
    let onTop = fitsAbove || (!fitsBelow && touch.y > bounds.midY)
    let preferredY =
      fitsAbove
      ? above : fitsBelow ? below : (onTop ? touch.y - offset - size.height : touch.y + offset)
    let y = max(inset, min(preferredY, bounds.height - size.height - inset))
    panel.frame = CGRect(x: x, y: y, width: width, height: size.height)

    let tipX = min(max(visible.midX, x + 21), panel.frame.maxX - 21)
    let baseY = onTop ? panel.frame.maxY : panel.frame.minY
    let direction: CGFloat = onTop ? 1 : -1
    let path = UIBezierPath(roundedRect: panel.frame, cornerRadius: 13)
    // Wind the arrow clockwise, like the rounded rectangle, to keep the seam filled.
    path.move(to: CGPoint(x: tipX + direction * 9, y: baseY - direction))
    path.addLine(to: CGPoint(x: tipX, y: baseY + direction * arrowHeight))
    path.addLine(to: CGPoint(x: tipX - direction * 9, y: baseY - direction))
    path.close()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shape.path = path.cgPath
    shape.shadowPath = path.cgPath
    CATransaction.commit()
  }
}
