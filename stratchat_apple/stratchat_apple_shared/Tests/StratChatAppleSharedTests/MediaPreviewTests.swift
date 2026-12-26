import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import StratChatAppleShared

@Test func previewIsSeparateAndBounded() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    let encoder = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(encoder, image, nil)
    try #require(CGImageDestinationFinalize(encoder))
    let original = try Data(contentsOf: url)
    let preview = await MediaPreview.generate(url)
    let jpeg = try #require(preview.jpeg)
    #expect(jpeg.count <= 96 * 1024)
    let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(decoded.width == 480 && decoded.height == 270)
    #expect(try Data(contentsOf: url) == original)
}

@Test func rejectInvalidPreviewReferences() throws {
    var file = try JSONDecoder().decode(Attachment.self, from: Data(#"{"key":"x","name":"x.mov","size":500}"#.utf8))
    #expect(file.previewFile == nil)
    file.thumbnail = .init(key: "x", size: 500)
    #expect(file.previewFile == nil)
    file.thumbnail = .init(key: "x.thumb.jpg", size: 98305)
    #expect(file.previewFile == nil)
    file.thumbnail = .init(key: "x.thumb.jpg", size: 100)
    #expect(file.previewFile?.key == "x.thumb.jpg")
}

@MainActor @Test func videoPreviewUsesLocalFrameAndDuration() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? URLError(.cannotCreateFile) }
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 160, 120, kCVPixelFormatType_32BGRA, nil, &buffer)
    let frame = try #require(buffer)
    CVPixelBufferLockBaseAddress(frame, [])
    memset(CVPixelBufferGetBaseAddress(frame), 185, CVPixelBufferGetDataSize(frame))
    CVPixelBufferUnlockBaseAddress(frame, [])
    try #require(adaptor.append(frame, withPresentationTime: .zero))
    writer.endSession(atSourceTime: CMTime(seconds: 2, preferredTimescale: 600))
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? URLError(.cannotCreateFile) }
    let preview = await MediaPreview.generate(url)
    #expect(preview.duration == 2)
    let jpeg = try #require(preview.jpeg)
    #expect(jpeg.count <= 96 * 1024)
    #expect(jpeg.starts(with: [0xff, 0xd8]))

    // Decode through the actual AVFoundation resource loader without a network ticket.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = MediaCache(server: "local", user: "player", root: root)
    let size = try Data(contentsOf: url).count
    try #require(await cache.store(url, key: "movie", size: size))
    let source = VideoSource(key: "movie", size: size, cache: cache) { throw URLError(.notConnectedToInternet) }
    let loader = VideoLoader(source: source, type: .quickTimeMovie)
    let asset = AVURLAsset(url: URL(string: "stratchat-video://local/test.mov")!)
    asset.resourceLoader.setDelegate(loader, queue: .main)
    defer { withExtendedLifetime(loader) {} }
    let frameResult = try await AVAssetImageGenerator(asset: asset).image(at: .zero)
    #expect(frameResult.image.width == 160)

    let item = AVPlayerItem(asset: asset)
    let player = StreamingPlayer.make(item: item, loader: loader)
    player.isMuted = true
    player.play()
    for _ in 0..<100 {
        if player.currentTime().seconds > 0.05 || item.status == .failed { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(player.currentTime().seconds > 0.05)
    player.pause()
    try await Task.sleep(for: .milliseconds(150))
    #expect(player.timeControlStatus == .paused)
}
