import Foundation

@MainActor
public struct AttachmentViewModel {
  private let store: StratChatStore
  public init(_ store: StratChatStore) { self.store = store }

  /// The presenting view owns the temporary file until its last consumer releases it.
  public func download(
    key: String, name: String, size: Int = 0, silent: Bool = false, completion: @escaping (URL?) -> Void
  ) {
    guard let cache = store.mediaCache else { return completion(nil) }
    let file = Attachment(key: key, name: name, size: size)
    Task { @MainActor in
      do {
        let result = try await cache.preview(
          key: key, name: name, size: size, cacheable: file.isMedia
        ) { [store] in
          let url = try await store.downloadURL(key: key, cache: cache)
          try Task.checkCancellation()
          let (temp, response) = try await URLSession.shared.download(from: url)
          guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temp)
            throw URLError(.badServerResponse)
          }
          return temp
        }
        guard store.mediaCache === cache else {
          try? FileManager.default.removeItem(at: result)
          return completion(nil)
        }
        completion(result)
      } catch {
        if !silent && store.mediaCache === cache {
          store.notice = tr("ui.downloadFailedArg", error.localizedDescription)
        }
        completion(nil)
      }
    }
  }
}
