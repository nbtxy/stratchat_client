import Foundation
import Testing
@testable import StratChatAppleShared

private actor TestDownloads {
  private(set) var count = 0
  func fetch(bytes: Int = 4) async throws -> URL {
    count += 1
    try await Task.sleep(for: .milliseconds(30))
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(repeating: 42, count: bytes).write(to: path)
    return path
  }
}

private func tmp() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

@Test(arguments: ["photo.jpg", "voice.m4a", "video.mp4"])
func simultaneousAndOfflineMedia(_ name: String) async throws {
  let root = tmp()
  defer { try? FileManager.default.removeItem(at: root) }
  let transfers = TestDownloads()
  let cache = MediaCache(server: "test", user: "a", root: root)
  let file = Attachment(key: "chat/a/1", name: name, size: 4)
  #expect(file.isMedia)
  @Sendable func open(_ cache: MediaCache) async throws -> URL {
    try await cache.preview(key: file.key, name: name, size: 4, cacheable: true) {
      try await transfers.fetch()
    }
  }
  async let first = open(cache)
  async let second = open(cache)
  let (a, b) = try await (first, second)
  #expect(a != b)
  try FileManager.default.removeItem(at: a)
  #expect(try Data(contentsOf: b).count == 4)
  try FileManager.default.removeItem(at: b)
  let restarted = MediaCache(server: "test", user: "a", root: root)
  let offline = try await open(restarted)
  defer { try? FileManager.default.removeItem(at: offline) }
  #expect(offline.pathExtension == (name as NSString).pathExtension)
  #expect(await transfers.count == 1)
}

@Test func mediaUploadsEvictionAndIsolation() async throws {
  let root = tmp(), source = tmp()
  defer {
    try? FileManager.default.removeItem(at: root)
    try? FileManager.default.removeItem(at: source)
  }
  let transfers = TestDownloads()
  let cache = MediaCache(server: "test", user: "a", root: root, limit: 4)
  try Data(repeating: 1, count: 4).write(to: source)
  #expect(await cache.store(source, key: "one", size: 4))
  func open(_ cache: MediaCache, key: String = "one") async throws {
    let url = try await cache.preview(key: key, name: "clip.mov", size: 4, cacheable: true) {
      try await transfers.fetch()
    }
    try FileManager.default.removeItem(at: url)
  }
  try await open(cache)
  #expect(await transfers.count == 0)
  try await open(MediaCache(server: "test", user: "b", root: root))
  try await open(MediaCache(server: "other", user: "a", root: root))
  #expect(await transfers.count == 2)
  try await open(cache, key: "two")
  try await open(cache)
  #expect(await transfers.count == 4)
  await cache.clear()
  try await open(MediaCache(server: "test", user: "a", root: root))
  #expect(await transfers.count == 5)
}

@Test func invalidMediaRetriesAndLogoutCancelsPendingDownloads() async throws {
  let root = tmp()
  defer { try? FileManager.default.removeItem(at: root) }
  let transfers = TestDownloads()
  let cache = MediaCache(server: "test", user: "a", root: root)
  await #expect(throws: URLError.self) {
    try await cache.preview(key: "one", name: "voice.m4a", size: 4, cacheable: true) {
      try await transfers.fetch(bytes: 2)
    }
  }
  let pending = Task {
    try await cache.preview(key: "one", name: "voice.m4a", size: 4, cacheable: true) {
      try await transfers.fetch()
    }
  }
  while await transfers.count < 2 { await Task.yield() }
  await cache.clear()
  await #expect(throws: CancellationError.self) { try await pending.value }
  let next = MediaCache(server: "test", user: "a", root: root)
  let result = try await next.preview(key: "one", name: "voice.m4a", size: 4, cacheable: true) {
    try await transfers.fetch()
  }
  defer { try? FileManager.default.removeItem(at: result) }
  #expect(await transfers.count == 3)
}

@Test func streamedPartsAreAlignedMergedAndReusable() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let cache = MediaCache(server: "local", user: "me", root: root)
  let network = TestDownloads()
  let block = VideoSource.block
  let size = block * 6 + 13
  let fetch: @Sendable () async throws -> Data = {
    try await cache.videoPart(key: "movie", size: size, range: 0..<block) {
      try await network.fetch(bytes: block)
    }
  }
  async let a = fetch()
  async let b = fetch()
  let results = try await (a, b)
  #expect(results.0 == results.1)
  #expect(await network.count == 1)
  let tail = (size - 13)..<size
  _ = try await cache.videoPart(key: "movie", size: size, range: tail) {
    try await network.fetch(bytes: 13)
  }
  let source = VideoSource(key: "movie", size: size, cache: cache) { throw URLError(.notConnectedToInternet) }
  #expect(try await source.read(at: block - 4, until: size).count == 4)
  #expect(try await source.read(at: size - 7, until: size).count == 7)
  await #expect(throws: URLError.self) { try await source.read(at: block, until: size) }
  await cache.clear()
  await #expect(throws: CancellationError.self) { try await source.read(at: 0, until: 1) }
}
