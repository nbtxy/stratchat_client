import CryptoKit
import Foundation

/// The shared file is private to the cache. Each player or preview owns its own disposable copy.
actor MediaCache {
  private let folder: URL
  private let limit: Int
  private let fm = FileManager.default
  private var valid = true
  private var pending: [String: Task<Source, Error>] = [:]

  private final class Source: Sendable {
    let url: URL
    let temporary: Bool
    init(_ url: URL, temporary: Bool = false) {
      self.url = url
      self.temporary = temporary
    }
    deinit {
      if temporary { try? FileManager.default.removeItem(at: url) }
    }
  }

  init(server: String, user: String, root: URL = URL.cachesDirectory,
       limit: Int = 256 * 1024 * 1024) {
    self.limit = limit
    folder = root.appendingPathComponent("StratChatMedia", isDirectory: true)
      .appendingPathComponent(Self.digest(server + "\0" + user), isDirectory: true)
  }

  private static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func path(_ key: String) -> URL {
    folder.appendingPathComponent(Self.digest(key))
  }

  private func matches(_ url: URL, size: Int) -> Bool {
    guard let actual = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
    return actual > 0 && (size <= 0 || actual == size)
  }

  private func trim(keeping newest: URL, bytes: Int) {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
    guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
    else { return }
    let entries = items.compactMap { url -> (URL, Date, Int)? in
      guard url.lastPathComponent != newest.lastPathComponent,
        let attrs = try? url.resourceValues(forKeys: keys) else { return nil }
      return (url, attrs.contentModificationDate ?? .distantPast, attrs.fileSize ?? 0)
    }.sorted { $0.1 > $1.1 }
    var used = bytes
    for (index, entry) in entries.enumerated() {
      if index >= 511 || used + entry.2 > limit {
        try? fm.removeItem(at: entry.0)
      } else {
        used += entry.2
      }
    }
  }

  /// Uploads enter the same cache before the picker or recorder releases its file.
  @discardableResult
  func store(_ source: URL, key: String, size: Int) -> Bool {
    guard valid, size > 0, size <= limit, matches(source, size: size) else { return false }
    let target = path(key)
    if matches(target, size: size) { return true }
    let stage = folder.appendingPathComponent(UUID().uuidString)
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: stage) }
      try fm.copyItem(at: source, to: stage)
      guard matches(stage, size: size) else { return false }
      if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
      try fm.moveItem(at: stage, to: target)
      try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
      trim(keeping: target, bytes: size)
      return true
    } catch { return false }
  }

  private func source(key: String, size: Int, cacheable: Bool,
                      download: @escaping @Sendable () async throws -> URL) async throws -> Source {
    guard valid else { throw CancellationError() }
    let target = path(key)
    if cacheable && matches(target, size: size) {
      try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
      return Source(target)
    }
    if let task = pending[key] { return try await task.value }
    let task = Task {
      let file = Source(try await download(), temporary: true)
      try Task.checkCancellation()
      guard matches(file.url, size: size) else { throw URLError(.cannotDecodeContentData) }
      if cacheable { store(file.url, key: key, size: size) }
      return file
    }
    pending[key] = task
    defer { pending[key] = nil }
    return try await task.value
  }

  func preview(key: String, name: String, size: Int, cacheable: Bool,
               download: @escaping @Sendable () async throws -> URL) async throws -> URL {
    let file = try await source(key: key, size: size, cacheable: cacheable, download: download)
    guard valid, matches(file.url, size: size) else { throw URLError(.resourceUnavailable) }
    let safe = String(name.replacingOccurrences(of: "/", with: "_").suffix(48))
    let preview = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + safe)
    try fm.copyItem(at: file.url, to: preview)
    return preview
  }

  // Existing uploads and previously downloaded movies can satisfy ranges offline.
  func videoPart(key: String, size: Int, range: Range<Int>,
                 download: @escaping @Sendable () async throws -> URL) async throws -> Data {
    guard valid else { throw CancellationError() }
    let whole = path(key)
    if matches(whole, size: size) {
      let handle = try FileHandle(forReadingFrom: whole)
      defer { try? handle.close() }
      try handle.seek(toOffset: UInt64(range.lowerBound))
      guard let bytes = try handle.read(upToCount: range.count), bytes.count == range.count
      else { throw URLError(.cannotDecodeContentData) }
      try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: whole.path)
      return bytes
    }
    let part = try await source(key: "video/\(size)/\(range.lowerBound)/\(key)", size: range.count,
                                cacheable: true, download: download)
    guard valid else { throw CancellationError() }
    return try Data(contentsOf: part.url)
  }

  func clear() {
    valid = false
    for task in pending.values { task.cancel() }
    pending.removeAll()
    try? fm.removeItem(at: folder)
  }
}
