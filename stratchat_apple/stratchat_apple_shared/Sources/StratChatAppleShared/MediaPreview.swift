import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct MediaPreview: Sendable {
    let jpeg: Data?
    let duration: Int?

    static func generate(_ url: URL) async -> Self {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if type?.conforms(to: .image) == true {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return Self(jpeg: nil, duration: nil)
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480,
            ]
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            return Self(jpeg: image.flatMap(compress), duration: nil)
        }
        let video = type?.conforms(to: .movie) == true
        guard video || type?.conforms(to: .audio) == true else {
            return Self(jpeg: nil, duration: nil)
        }
        let asset = AVURLAsset(url: url)
        let seconds = try? await asset.load(.duration).seconds
        let duration = seconds.flatMap { $0.isFinite && $0 > 0 && $0 <= 86400 ? max(1, Int($0.rounded())) : nil }
        guard video else { return Self(jpeg: nil, duration: duration) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let time = CMTime(seconds: min(0.5, (seconds ?? 0) * 0.1), preferredTimescale: 600)
        let frame = try? await generator.image(at: time)
        return Self(jpeg: frame.flatMap { compress($0.image) }, duration: duration)
    }

    private static func compress(_ image: CGImage) -> Data? {
        for quality in [0.76, 0.58, 0.40, 0.25] {
            let data = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(encoder, image, options)
            if CGImageDestinationFinalize(encoder), data.length <= 96 * 1024 { return data as Data }
        }
        return nil
    }
}
