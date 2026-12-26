import AVFoundation
import UniformTypeIdentifiers

actor VideoSource {
  static let block = 512 * 1024
  let key: String
  let size: Int
  let cache: MediaCache
  let sign: @Sendable () async throws -> URL
  private var signed: URL?

  init(key: String, size: Int, cache: MediaCache, sign: @escaping @Sendable () async throws -> URL) {
    self.key = key
    self.size = size
    self.cache = cache
    self.sign = sign
  }

  func read(at offset: Int, until end: Int) async throws -> Data {
    guard offset >= 0, offset < end, end <= size else { throw URLError(.badServerResponse) }
    let start = offset / Self.block * Self.block
    let range = start..<min(start + Self.block, size)
    let bytes = try await cache.videoPart(key: key, size: size, range: range) {
      try await self.fetch(range)
    }
    guard bytes.count == range.count else { throw URLError(.cannotDecodeContentData) }
    return bytes.subdata(in: (offset - start)..<(min(end, range.upperBound) - start))
  }

  private func fetch(_ range: Range<Int>) async throws -> URL {
    let bounds = "\(range.lowerBound)-\(range.upperBound - 1)"
    for attempt in 0...1 {
      if signed == nil { signed = try await sign() }
      guard let signed else { throw URLError(.badURL) }
      try Task.checkCancellation()
      var request = URLRequest(url: signed, cachePolicy: .reloadIgnoringLocalCacheData)
      request.setValue("bytes=" + bounds, forHTTPHeaderField: "Range")
      let (file, response) = try await URLSession.shared.download(for: request)
      let http = response as? HTTPURLResponse
      if http?.statusCode == 206,
        http?.value(forHTTPHeaderField: "Content-Range") == "bytes \(bounds)/\(size)" { return file }
      try? FileManager.default.removeItem(at: file)
      if attempt == 0, [401, 403].contains(http?.statusCode ?? 0) {
        self.signed = nil
        continue
      }
      throw URLError(.badServerResponse)
    }
    throw URLError(.userAuthenticationRequired)
  }
}

// AVFoundation requests arbitrary byte ranges, including the end of non-fast-start MOVs.
@MainActor
final class VideoLoader: NSObject, @preconcurrency AVAssetResourceLoaderDelegate {
  let source: VideoSource
  let type: UTType
  private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

  init(source: VideoSource, type: UTType) {
    self.source = source
    self.type = type
  }

  func resourceLoader(_ loader: AVAssetResourceLoader,
                      shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
    if let info = request.contentInformationRequest {
      info.contentType = type.identifier
      info.contentLength = Int64(source.size)
      info.isByteRangeAccessSupported = true
      request.finishLoading()
      return true
    }
    guard let data = request.dataRequest else { return false }
    let id = ObjectIdentifier(request)
    tasks[id] = Task { [weak self, source] in
      defer { self?.tasks[id] = nil }
      let end = data.requestsAllDataToEndOfResource ? source.size
        : min(source.size, Int(data.requestedOffset) + data.requestedLength)
      do {
        while data.currentOffset < end {
          try Task.checkCancellation()
          let bytes = try await source.read(at: Int(data.currentOffset), until: end)
          guard !Task.isCancelled, !request.isCancelled else { return }
          data.respond(with: bytes)
        }
        request.finishLoading()
      } catch {
        if !request.isCancelled { request.finishLoading(with: error) }
      }
    }
    return true
  }

  func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
    tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
  }

  deinit { for task in tasks.values { task.cancel() } }
}

// Keep automatic stall recovery, but do not wait for a slow connection to buffer the entire movie.
@MainActor
final class StreamingPlayer: AVPlayer {
  private var videoLoader: VideoLoader?
  private var bufferObservation: NSKeyValueObservation?
  private var playbackObservation: NSKeyValueObservation?

  static func make(item: AVPlayerItem, loader: VideoLoader) -> StreamingPlayer {
    let player = StreamingPlayer(playerItem: item)
    player.configure(item: item, loader: loader)
    return player
  }

  private func configure(item: AVPlayerItem, loader: VideoLoader) {
    videoLoader = loader
    bufferObservation = item.observe(\.loadedTimeRanges, options: [.new]) { @Sendable [weak self] _, _ in
      Task { @MainActor in self?.startIfBuffered() }
    }
    playbackObservation = observe(\.timeControlStatus, options: [.new]) { @Sendable [weak self] _, _ in
      Task { @MainActor in self?.startIfBuffered() }
    }
  }

  private func startIfBuffered() {
    guard timeControlStatus == .waitingToPlayAtSpecifiedRate,
          reasonForWaitingToPlay == .toMinimizeStalls,
          let item = currentItem, item.status == .readyToPlay, !item.isPlaybackBufferEmpty else { return }
    let now = item.currentTime()
    for value in item.loadedTimeRanges {
      let range = value.timeRangeValue
      if range.containsTime(now), (range.end - now).seconds >= 1 {
        playImmediately(atRate: rate > 0 ? rate : defaultRate)
        return
      }
    }
  }
}

extension StratChatStore {
  public func videoPlayer(key: String, name: String, size: Int) -> AVPlayer? {
    guard let cache = mediaCache, (1...50 * 1024 * 1024).contains(size),
      let type = UTType(filenameExtension: (name as NSString).pathExtension.lowercased()),
      type.conforms(to: .movie) else { return nil }
    let source = VideoSource(key: key, size: size, cache: cache) { [weak self] in
      guard let self else { throw CancellationError() }
      return try await self.downloadURL(key: key, cache: cache)
    }
    let loader = VideoLoader(source: source, type: type)
    let asset = AVURLAsset(url: URL(string: "stratchat-video://local/")!.appendingPathComponent(name))
    asset.resourceLoader.setDelegate(loader, queue: .main)
    let item = AVPlayerItem(asset: asset)
    item.preferredForwardBufferDuration = 6
    return StreamingPlayer.make(item: item, loader: loader)
  }
}
