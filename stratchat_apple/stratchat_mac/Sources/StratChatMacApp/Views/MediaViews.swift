import AVKit
import AVFoundation
import QuickLook
import StratChatAppleShared
import SwiftUI
import UniformTypeIdentifiers

struct FileButton: View {
  @Bindable var store: StratChatStore
  let key: String
  let name: String
  var size: Int? = nil
  var thumbnail: Attachment?
  @State private var cover: NSImage?
  @State private var player: AVPlayer?
  @State private var path: URL?
  @State private var working = false
  var body: some View {
    Button(action: download) {
      HStack {
        if let cover {
          Image(nsImage: cover).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 160)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
              if UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .movie) == true {
                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white).shadow(radius: 3)
              }
            }
        }
        if working {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: name.hasSuffix(".m4a") ? "waveform" : "doc.fill")
            .font(.title2).foregroundStyle(.red)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text(name).font(.subheadline.bold()).lineLimit(2)
          if let size {
            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Image(systemName: "chevron.right").foregroundStyle(.secondary)
      }.padding(12).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }.buttonStyle(.plain).disabled(working).quickLookPreview($path)
      .sheet(isPresented: Binding(get: { player != nil }, set: { if !$0 { closeVideo() } })) {
        VStack {
          VideoPlayer(player: player).frame(minWidth: 560, minHeight: 320)
            .onAppear { player?.play() }
          Button(tr("ui.close"), action: closeVideo).keyboardShortcut(.cancelAction)
        }.padding()
      }
      .task(id: thumbnail?.key) {
        cover = nil
        guard let thumbnail else { return }
        AttachmentViewModel(store).download(
          key: thumbnail.key, name: thumbnail.name, size: thumbnail.size, silent: true
        ) { url in
          guard let url else { return }
          defer { try? FileManager.default.removeItem(at: url) }
          if let bytes = try? Data(contentsOf: url) { cover = NSImage(data: bytes) }
        }
      }
      .onChange(of: path) { old, new in
        if let old, new == nil {
          try? FileManager.default.removeItem(at: old)
        }
      }
  }
  private func closeVideo() {
    player?.pause()
    player = nil
  }
  private func download() {
    if let video = store.videoPlayer(key: key, name: name, size: size ?? 0) {
      player = video
      return
    }
    working = true
    AttachmentViewModel(store).download(key: key, name: name, size: size ?? 0) { target in
      working = false
      path = target
    }
  }
}

struct VoiceButton: View {
  @Bindable var store: StratChatStore
  let cid: String
  @State private var recorder: AVAudioRecorder?
  @State private var confirm = false
  @Environment(\.scenePhase) private var phase
  @State private var starting = false
  var body: some View {
    HStack {
      if recorder != nil {
        Button(tr("ui.cancel")) { cancel() }.buttonStyle(.borderless)
      }
      Button {
        if recorder != nil {
          stop()
        } else if !starting {
          starting = true
          Task {
            await start()
            starting = false
          }
        }
      } label: {
        Image(systemName: recorder == nil ? "mic.fill" : "stop.circle.fill")
          .font(.title3).foregroundStyle(recorder == nil ? Color.primary : .red)
      }.buttonStyle(.plain).accessibilityLabel(recorder == nil ? tr("ui.recordVoiceMessage") : tr("ui.stopRecording"))
    }
    .confirmationDialog(tr("ui.sendThisVoiceMessage"), isPresented: $confirm, titleVisibility: .visible) {
      Button(tr("ui.sendVoiceMessage")) {
        if let url = recorder?.url { store.sendFile(url, in: cid, temporary: true) }
        recorder = nil
      }
      Button(tr("ui.cancel"), role: .cancel) { cancel() }
    }
    .onDisappear { cancel() }
    .onChange(of: phase) { if phase != .active { cancel() } }
    .onChange(of: cid) { cancel() }
    .task(id: recorder?.url) {
      guard let url = recorder?.url else { return }
      do { try await Task.sleep(for: .seconds(120)) } catch { return }
      if recorder?.url == url && !confirm { stop() }
    }
    .onChange(of: store.navigation.tab) { cancel() }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSessionInterruption)) { _ in
      cancel()
    }
  }

  private var AVAudioSessionInterruption: Notification.Name {

    NSApplication.didResignActiveNotification

  }

  private func deactivate() {

  }

  private func stop() {
    recorder?.stop()
    deactivate()
    confirm = true
  }

  private func cancel() {
    guard recorder != nil else { return }
    confirm = false
    recorder?.stop()
    deactivate()
    recorder?.deleteRecording()
    recorder = nil
  }

  private func start() async {
    guard await AVCaptureDevice.requestAccess(for: .audio) else {
      store.notice = tr("ui.allowMicrophoneAccessInSystemSettings")
      return
    }
    guard phase == .active && store.navigation.visibleChatID == cid else { return }
    do {

      let url = FileManager.default.temporaryDirectory.appendingPathComponent(
        tr("ui.voiceArgM4a", String(describing: Int(Date().timeIntervalSince1970))))
      let audio = try AVAudioRecorder(
        url: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
        ])
      guard audio.record(forDuration: 120) else { throw URLError(.cannotCreateFile) }
      recorder = audio
    } catch {
      deactivate()
      store.notice = tr("ui.couldNotRecordAudioArg", error.localizedDescription)
    }
  }
}
