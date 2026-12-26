import AppKit
import CoreImage.CIFilterBuiltins
import StratChatAppleShared
import SwiftUI
import UniformTypeIdentifiers

func copyText(_ text: String) {

  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(text, forType: .string)

}

struct CodeView: View {
  let url: URL
  let name: String
  var body: some View {
    VStack(spacing: 20) {
      Text(name).font(.title2.bold())
      if let code {
        Image(decorative: code, scale: 1).interpolation(.none).resizable().scaledToFit()
          .frame(maxWidth: 245, maxHeight: 245).padding(18).background(
            .white, in: RoundedRectangle(cornerRadius: 18))
      }
      Text(tr("ui.scanWithStratchatToAddAs")).font(.callout).foregroundStyle(.secondary)
      ShareLink(item: url) { Label(tr("ui.shareLink"), systemImage: "square.and.arrow.up") }
    }.padding().navigationTitle(tr("ui.qrCode"))
  }
  private var code: CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(url.absoluteString.utf8)
    guard let output = filter.outputImage else { return nil }
    return CIContext().createCGImage(output, from: output.extent)
  }
}

struct ScanView: View {
  @Bindable var store: StratChatStore
  @State private var file = false
  @State private var error = ""
  let close: () -> Void
  var finish: (() -> Void)? = nil
  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {

        Button(tr("ui.readQrCodeFromImage")) { file = true }.buttonStyle(.borderedProminent)
        Text(error).foregroundStyle(.red)
      }.padding().navigationTitle(tr("ui.scanQrCode")).sheetClose(action: close)
        .fileImporter(isPresented: $file, allowedContentTypes: [.image]) { result in
          guard let url = try? result.get() else { return }
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          guard let image = CIImage(contentsOf: url),
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil),
            let value = (detector.features(in: image).first as? CIQRCodeFeature)?.messageString
          else {
            error = tr("ui.noQrCodeFound")
            return
          }
          read(value)
        }
    }.dialogSize()
  }
  private func read(_ text: String) {
    guard let url = URL(string: text) else {
      error = tr("ui.invalidQrCode")
      return
    }
    close()
    finish?()
    store.handleUniversalLink(url)
  }
}
