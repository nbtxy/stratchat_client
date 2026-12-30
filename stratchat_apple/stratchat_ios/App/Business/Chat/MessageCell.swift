import StratChatAppleShared
import UIKit

final class MessageCell: UITableViewCell {
  var onLongPress: ((ChatMessageItem, UIView, CGPoint) -> Void)?
  var onPhoto: ((UIImage) -> Void)?
  var onOpen: ((ChatMessageItem) -> Void)?
  var onRead: ((String) -> Void)?
  var onQuote: ((String) -> Void)?
  var onRetry: ((ChatMessageItem) -> Void)?
  private var interaction = MessageInteraction.notice
  private var replyID: String?
  private var item: ChatMessageItem?
  private let avatar = UIImageView()
  private let initial = UILabel()
  private let nickname = UILabel()
  private var avatarTask: Task<Void, Never>?
  private var avatarURL: URL?
  private let bubble = UIView()
  private let message = UILabel()
  private let cover = UIImageView()
  private let playIcon = UIImageView()
  private let videoTime = UILabel()
  private let wave = UIImageView()
  private var previewTask: Task<Void, Never>?
  private var seconds: Int?
  private var isPlaying = false
  private lazy var mediaWidth = bubble.widthAnchor.constraint(equalToConstant: 184)
  private lazy var mediaHeight = bubble.heightAnchor.constraint(equalToConstant: 142)
  private lazy var labelLeading = message.leadingAnchor.constraint(
    equalTo: bubble.leadingAnchor, constant: 14)
  private let detail = UILabel()
  private let quote = UILabel()
  private let column = UIStackView()
  private lazy var incoming = [
    avatar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
    column.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
    column.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -36),
  ]
  private lazy var outgoing = [
    avatar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
    column.trailingAnchor.constraint(equalTo: avatar.leadingAnchor, constant: -10),
    column.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 36),
  ]
  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    column.axis = .vertical
    column.spacing = 5
    column.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(column)
    avatar.translatesAutoresizingMaskIntoConstraints = false
    avatar.layer.cornerRadius = 7
    avatar.layer.cornerCurve = .continuous
    avatar.contentMode = .scaleAspectFill
    avatar.isAccessibilityElement = true
    avatar.isUserInteractionEnabled = true
    avatar.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(viewAvatar)))
    quote.isUserInteractionEnabled = true
    quote.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(viewQuote)))
    detail.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(retry)))
    let tap = UITapGestureRecognizer(target: self, action: #selector(openBubble))
    let double = UITapGestureRecognizer(target: self, action: #selector(readBubble))
    double.numberOfTapsRequired = 2
    tap.require(toFail: double)
    bubble.addGestureRecognizer(tap)
    bubble.addGestureRecognizer(double)
    initial.translatesAutoresizingMaskIntoConstraints = false
    initial.font = .systemFont(ofSize: 18, weight: .semibold)
    initial.textAlignment = .center
    initial.adjustsFontSizeToFitWidth = true
    avatar.addSubview(initial)
    nickname.font = .preferredFont(forTextStyle: .caption1)
    nickname.textColor = .secondaryLabel
    nickname.adjustsFontForContentSizeCategory = true
    avatar.clipsToBounds = true
    contentView.addSubview(avatar)
    for label in [message, detail, quote] {
      label.numberOfLines = 0
      label.adjustsFontForContentSizeCategory = true
    }
    detail.font = .preferredFont(forTextStyle: .caption1)
    quote.font = .preferredFont(forTextStyle: .footnote)
    quote.textColor = .secondaryLabel
    quote.numberOfLines = 2
    message.font = .preferredFont(forTextStyle: .body)
    message.translatesAutoresizingMaskIntoConstraints = false
    bubble.layer.cornerRadius = 17
    bubble.layer.cornerCurve = .continuous
    bubble.addSubview(message)
    bubble.clipsToBounds = true
    mediaWidth.priority = .defaultHigh
    cover.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cover.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    cover.contentMode = .scaleAspectFill
    cover.clipsToBounds = true
    cover.backgroundColor = .secondarySystemFill
    playIcon.contentMode = .scaleAspectFit
    playIcon.tintColor = .white
    playIcon.layer.shadowOpacity = 0.4
    playIcon.layer.shadowRadius = 4
    playIcon.layer.shadowOffset = .zero
    videoTime.backgroundColor = UIColor.black.withAlphaComponent(0.55)
    videoTime.textColor = .white
    videoTime.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    videoTime.layer.cornerRadius = 5
    videoTime.clipsToBounds = true
    wave.contentMode = .scaleAspectFit
    for child in [cover, playIcon, videoTime, wave] {
      child.translatesAutoresizingMaskIntoConstraints = false
      bubble.addSubview(child)
    }
    bubble.addGestureRecognizer(
      UILongPressGestureRecognizer(target: self, action: #selector(showMenu(_:))))
    [nickname, quote, bubble, detail].forEach { column.addArrangedSubview($0) }
    NSLayoutConstraint.activate([
      avatar.topAnchor.constraint(equalTo: column.topAnchor),
      initial.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
      initial.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
      initial.widthAnchor.constraint(equalToConstant: 34),
      avatar.widthAnchor.constraint(equalToConstant: 40),
      avatar.heightAnchor.constraint(equalToConstant: 40),
      column.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
      column.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
      column.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.78),
      cover.topAnchor.constraint(equalTo: bubble.topAnchor),
      cover.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
      cover.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
      cover.trailingAnchor.constraint(equalTo: bubble.trailingAnchor),
      playIcon.centerXAnchor.constraint(equalTo: bubble.centerXAnchor),
      playIcon.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
      playIcon.widthAnchor.constraint(equalToConstant: 44),
      playIcon.heightAnchor.constraint(equalToConstant: 44),
      videoTime.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -8),
      videoTime.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -10),
      wave.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
      wave.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 13),
      wave.widthAnchor.constraint(equalToConstant: 24),
      wave.heightAnchor.constraint(equalToConstant: 24),
      labelLeading,
      message.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
      message.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 10),
      message.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -10),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
  override func prepareForReuse() {
    super.prepareForReuse()
    cancelPreview()
    avatarTask?.cancel()
    avatarTask = nil
    avatarURL = nil
    avatar.image = nil
    item = nil
    interaction = .notice
    onLongPress = nil
    onPhoto = nil
    onRead = nil
    onOpen = nil
    onQuote = nil
    onRetry = nil
  }

  @objc private func viewAvatar() {
    if let image = avatar.image { onPhoto?(image) }
  }
  @objc private func viewQuote() {
    if let replyID { onQuote?(replyID) }
  }
  @objc private func retry() {
    if let item, item.delivery_state == "failed" { onRetry?(item) }
  }
  @objc private func openBubble() {
    if let item { onOpen?(item) }
  }
  @objc private func readBubble() {
    guard let item else { return }
    switch interaction {
    case .text, .link: onRead?(message.text ?? item.content)
    default: openBubble()
    }
  }

  @objc private func showMenu(_ press: UILongPressGestureRecognizer) {
    guard press.state == .began, let item else { return }
    // Keep the composer as first responder while presenting actions for this bubble.
    let point = press.location(in: bubble)
    guard
      UIBezierPath(roundedRect: bubble.bounds, cornerRadius: bubble.layer.cornerRadius).contains(
        point)
    else { return }
    onLongPress?(item, bubble, point)
  }

  func configure(
    _ item: ChatMessageItem, mine: Bool, name: String, showName: Bool, avatarURL: URL?,
    members: [ConversationMemberItem] = []
  )
  {
    self.item = item
    interaction = MessageInteraction(item)
    nickname.text = name
    nickname.isHidden = !showName
    avatar.accessibilityLabel = mine ? tr("ui.myProfilePhoto") : tr("ui.argSProfilePhoto", name)
    avatar.backgroundColor = (mine ? AppColor.accent : UIColor.systemTeal).withAlphaComponent(0.16)
    initial.textColor = mine ? AppColor.accent : .label
    initial.text = String(name.prefix(1)).uppercased()
    if self.avatarURL != avatarURL || avatar.image == nil {
      avatarTask?.cancel()
      self.avatarURL = avatarURL
      avatar.image = nil
      initial.isHidden = false
      if let avatarURL {
        avatarTask = Task { [weak self] in
          guard let image = await AvatarImages.load(avatarURL), let self,
            self.avatarURL == avatarURL
          else { return }
          avatar.image = image
          initial.isHidden = true
        }
      }
    }
    NSLayoutConstraint.deactivate(mine ? incoming : outgoing)
    NSLayoutConstraint.activate(mine ? outgoing : incoming)
    column.alignment = mine ? .trailing : .leading
    bubble.backgroundColor = mine ? AppColor.accent : AppColor.bubble
    message.attributedText = nil
    message.font = .preferredFont(forTextStyle: .body)
    message.textColor = mine ? .white : .label
    cancelPreview()
    seconds = nil
    cover.image = nil
    message.text = nil
    wave.isHidden = true
    wave.removeAllSymbolEffects()
    cover.isHidden = true
    playIcon.isHidden = true
    videoTime.isHidden = true
    videoTime.text = nil
    message.isHidden = false
    message.textAlignment = .natural
    labelLeading.constant = 14
    mediaWidth.isActive = false
    mediaHeight.isActive = false
    bubble.isAccessibilityElement = false
    bubble.accessibilityIdentifier = nil
    bubble.accessibilityLabel = nil
    bubble.accessibilityValue = nil
    switch interaction {
    case .image, .video:
      let video: Bool
      if case .video = interaction { video = true } else { video = false }
      bubble.backgroundColor = .secondarySystemBackground
      bubble.isAccessibilityElement = true
      bubble.accessibilityTraits = [.image, .button]
      bubble.accessibilityLabel = video ? tr("ui.playVideo") : tr("ui.image")
      cover.isHidden = false
      message.isHidden = true
      playIcon.isHidden = false
      playIcon.image = UIImage(systemName: video ? "play.circle.fill" : "photo")
      mediaWidth.constant = 184
      mediaHeight.isActive = true
      mediaWidth.isActive = true
    case .audio:
      bubble.isAccessibilityElement = true
      bubble.accessibilityTraits = .button
      wave.isHidden = false
      wave.tintColor = message.textColor
      labelLeading.constant = 43
      message.textAlignment = .right
      mediaWidth.constant = 102
      mediaWidth.isActive = true
      updatePlayback(nil)
    case .file(let file):
      let size = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
      message.text = tr("ui.attachment") + file.name + "\n" + size
    default:
      if item.type == "markdown",
        let text = try? AttributedString(
          markdown: item.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
      {
        message.attributedText = NSAttributedString(text)
      } else if !members.isEmpty {
        let ranges = MentionHelper.mentionRanges(in: item.content, members: members)
        if ranges.isEmpty {
          message.text = item.content
        } else {
          let font = UIFont.preferredFont(forTextStyle: .body)
          let boldFont = UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
          let attr = NSMutableAttributedString(
            string: item.content,
            attributes: [.font: font, .foregroundColor: mine ? UIColor.white : UIColor.label]
          )
          let mentionColor: UIColor =
            mine ? UIColor(red: 0.86, green: 0.92, blue: 1.0, alpha: 1.0) : AppColor.accent
          for range in ranges {
            attr.addAttributes(
              [.foregroundColor: mentionColor, .font: boldFont],
              range: NSRange(range, in: item.content)
            )
          }
          message.attributedText = attr
        }
      } else {
        message.text = item.content
      }
    }
    let meta = MessageMetadata.decode(item.metadata_json)
    replyID = meta?.reply_to
    quote.text = meta?.quote.map { "▏" + $0 }
    quote.isHidden = quote.text == nil
    let status =
      item.delivery_state == "failed"
      ? tr("ui.failedToSendTapToRetry") : item.delivery_state == "pending" ? tr("ui.sending") : item.created_at.chatTime
    let privateTag =
      (!members.isEmpty && meta?.isPrivateMention == true && item.delivery_state != "failed")
      ? "🔒 " + tr("group.mentionPrivate") + " · " : ""
    detail.isUserInteractionEnabled = item.delivery_state == "failed"
    detail.text = privateTag + status
    detail.textColor = item.delivery_state == "failed" ? .systemRed : .secondaryLabel
  }

  func cancelPreview() {
    previewTask?.cancel()
    previewTask = nil
  }

  func loadPreview(from assets: ChatMediaAssets) {
    switch interaction {
    case .audio, .video, .image: break
    default: return
    }
    cancelPreview()
    let kind = interaction
    guard let key = kind.attachment?.key else { return }
    if let cached = assets.cachedPreview(key) {
      applyPreview(cached)
      return
    }
    previewTask = Task { [weak self, weak assets] in
      // Skip rows that only pass through the viewport during a fast scroll.
      do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
      assets?.preview(kind) { [weak self] preview in
        guard let self, self.interaction.attachment?.key == key, self.previewTask != nil else {
          return
        }
        self.applyPreview(preview)
      }
    }
  }

  private func applyPreview(_ preview: ChatMediaPreview?) {
    if let image = preview?.image, image.size.height > 0 {
      let ratio = image.size.width / image.size.height
      mediaWidth.constant = min(224, max(102, mediaHeight.constant * ratio))
    }
    seconds = preview?.seconds
    switch interaction {
    case .audio:
      mediaWidth.constant = 102 + CGFloat(min(seconds ?? 0, 60)) * 1.6
      renderVoice()
    case .video:
      cover.image = preview?.image
      if let seconds {
        let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
        videoTime.text = " " + time + " "
        videoTime.isHidden = false
        bubble.accessibilityValue = time
      }
      if preview?.image != nil { bubble.accessibilityIdentifier = "message.video.cover" }
    case .image:
      cover.image = preview?.image
      playIcon.isHidden = preview?.image != nil
      if preview?.image != nil {
        bubble.accessibilityIdentifier = "message.image.thumbnail"
      }
    default: break
    }
  }
  func updatePlayback(_ key: String?) {
    guard case .audio(let file) = interaction else { return }
    isPlaying = key == file.key
    renderVoice()
  }

  private func renderVoice() {
    wave.image = UIImage(systemName: isPlaying ? "waveform.circle.fill" : "waveform")
    wave.removeAllSymbolEffects()
    if isPlaying && !UIAccessibility.isReduceMotionEnabled {
      wave.addSymbolEffect(.pulse, options: .repeating)
    }
    message.text = seconds.map { "\($0)″" } ?? "…"
    bubble.accessibilityLabel = isPlaying ? tr("ui.stopPlayback") : tr("ui.playAudio")
    bubble.accessibilityValue = message.text
  }

  func highlightBubble() {
    UIView.animate(withDuration: 0.18, delay: 0, options: [.autoreverse, .allowUserInteraction]) {
      self.bubble.alpha = 0.4
    } completion: { _ in
      self.bubble.alpha = 1
    }
  }
}
