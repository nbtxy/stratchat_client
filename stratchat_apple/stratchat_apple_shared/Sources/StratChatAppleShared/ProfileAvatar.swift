import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ProfileAvatar: Sendable {
  case unchanged, remove
  case replace(Data)

  // Decode a bounded, oriented thumbnail and discard photo metadata before upload.
  public static func decode(_ data: Data) async -> CGImage? {
    await Task.detached(priority: .userInitiated) {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048,
      ]
      guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }.value
  }

  // The selection uses the oriented image's pixel coordinates, with a top-left origin.
  public static func jpeg(_ source: CGImage, selection: CGRect) -> Data? {
    let side = min(Int(selection.width.rounded()), source.width, source.height)
    guard side > 0 else { return nil }
    let crop = CGRect(
      x: max(0, min(Int(selection.minX.rounded()), source.width - side)),
      y: max(0, min(Int(selection.minY.rounded()), source.height - side)),
      width: side, height: side)
    guard let photo = source.cropping(to: crop),
      let context = CGContext(
        data: nil, width: 256, height: 256, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
    context.interpolationQuality = .high
    context.draw(photo, in: CGRect(x: 0, y: 0, width: 256, height: 256))
    let bytes = NSMutableData()
    guard let image = context.makeImage(),
      let target = CGImageDestinationCreateWithData(
        bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(target) else { return nil }
    return bytes as Data
  }
}
