import ImageIO
import StratChatAppleShared
import UIKit

/// A preview and the player may still be using the same file after cache eviction.
final class ChatMediaFile: Sendable {
  let url: URL
  init(_ url: URL) { self.url = url }
  deinit { try? FileManager.default.removeItem(at: url) }

  func image(maxPixels: Int) async -> CGImage? {
    await Task.detached(priority: .userInitiated) { [self] () -> CGImage? in
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        kCGImageSourceShouldCacheImmediately: true,
      ]
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }.value
  }
}

final class ChatMediaPreview {
  let image: UIImage?
  let seconds: Int?
  init(image: CGImage? = nil, seconds: Int? = nil) {
    self.image = image.map { UIImage(cgImage: $0) }
    self.seconds = seconds
  }
}

/// Per-conversation cache. Never use expiring signed URLs as cache keys.
@MainActor final class ChatMediaAssets {
  private let model: AttachmentViewModel
  private let files = NSCache<NSString, ChatMediaFile>()
  private let previews = NSCache<NSString, ChatMediaPreview>()
  private var loading: [String: [(ChatMediaFile?) -> Void]] = [:]
  private var waiting: [Attachment] = []
  private var active = 0
  private var rendering: [String: [(ChatMediaPreview?) -> Void]] = [:]

  init(_ store: StratChatStore) {
    model = AttachmentViewModel(store)
    files.totalCostLimit = 80 * 1024 * 1024
    files.countLimit = 32
    previews.totalCostLimit = 18 * 1024 * 1024
    previews.countLimit = 100
  }

  func fetch(
    _ file: Attachment, foreground: Bool = true, completion: @escaping (ChatMediaFile?) -> Void
  ) {
    if let hit = files.object(forKey: file.key as NSString) { return completion(hit) }
    if loading[file.key] != nil {
      loading[file.key]?.append(completion)
      if foreground, let index = waiting.firstIndex(where: { $0.key == file.key }) {
        let next = waiting.remove(at: index)
        waiting.insert(next, at: 0)
      }
      return
    }
    loading[file.key] = [completion]
    if foreground { waiting.insert(file, at: 0) } else { waiting.append(file) }
    startNext()
  }

  private func startNext() {
    guard active < 2, !waiting.isEmpty else { return }
    let file = waiting.removeFirst()
    active += 1
    model.download(key: file.key, name: file.name, size: file.size, silent: true) { [weak self] url in
      let asset = url.map(ChatMediaFile.init)
      guard let self else { return }
      if let asset { files.setObject(asset, forKey: file.key as NSString, cost: file.size) }
      active -= 1
      let callbacks = loading.removeValue(forKey: file.key) ?? []
      callbacks.forEach { $0(asset) }
      startNext()
    }
  }

  func cachedPreview(_ key: String) -> ChatMediaPreview? {
    previews.object(forKey: key as NSString)
  }

  func preview(_ kind: MessageInteraction, completion: @escaping (ChatMediaPreview?) -> Void) {
    guard let file = kind.attachment else { return }
    if let hit = cachedPreview(file.key) { return completion(hit) }
    if rendering[file.key] != nil {
      rendering[file.key]?.append(completion)
      return
    }
    // Legacy messages have no separate preview. Never fetch the original while scrolling.
    guard let preview = file.previewFile else {
      return completion(file.duration.map { ChatMediaPreview(seconds: $0) })
    }
    rendering[file.key] = [completion]
    fetch(preview, foreground: false) { [weak self] asset in
      guard let self else { return }
      Task { [weak self] in
        let image = await asset?.image(maxPixels: 480)
        let result = image.map { ChatMediaPreview(image: $0, seconds: file.duration) }
        guard let self else { return }
        if let result {
          let image = result.image?.cgImage
          let cost = (image?.bytesPerRow ?? 0) * (image?.height ?? 0)
          previews.setObject(result, forKey: file.key as NSString, cost: cost)
        }
        rendering.removeValue(forKey: file.key)?.forEach { $0(result) }
      }
    }
  }
}
