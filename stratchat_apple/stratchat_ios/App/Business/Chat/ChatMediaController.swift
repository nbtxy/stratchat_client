import AVFoundation
import AVKit
import QuickLook
import StratChatAppleShared
import UIKit

// AVAudioPlayer.play() and AVAudioRecorder.record() can activate the session
// internally. Keep the devices and the session together off the main actor.
private actor ChatAudioSession {
  enum Mode: Sendable {
    case playback(ChatMediaFile, @MainActor @Sendable () -> Void)
    case recording(URL)
    case inactive
  }

  private final class PlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    let finished: @MainActor @Sendable () -> Void
    nonisolated init(_ finished: @escaping @MainActor @Sendable () -> Void) { self.finished = finished }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
      Task { @MainActor [finished] in finished() }
    }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
      audioPlayerDidFinishPlaying(player, successfully: false)
    }
  }

  private static let shared = ChatAudioSession()
  @MainActor private static var lastTransition: Task<Bool, Never>?
  private var player: AVAudioPlayer?
  private var delegate: PlaybackDelegate?
  private var audioFile: ChatMediaFile?
  private var recorder: AVAudioRecorder?

  // An actor can accept new work while awaiting activation. Preserve the order
  // of user actions, including a stop immediately followed by another play.
  @MainActor @discardableResult
  static func transition(to mode: Mode) -> Task<Bool, Never> {
    let previous = lastTransition
    let task = Task {
      _ = await previous?.value
      return await shared.apply(mode)
    }
    lastTransition = task
    return task
  }

  private func apply(_ mode: Mode) async -> Bool {
    player?.stop()
    player = nil
    delegate = nil
    audioFile = nil
    recorder?.stop()
    recorder = nil
    let session = AVAudioSession.sharedInstance()
    do {
      switch mode {
      case .inactive:
        if #available(iOS 27, *) {
          return try await session.deactivate(options: .notifyOthersOnDeactivation)
        }
        try session.setActive(false, options: .notifyOthersOnDeactivation)
        return true
      case .recording:
        try session.setCategory(.playAndRecord, options: .defaultToSpeaker)
      case .playback:
        try session.setCategory(.playback)
      }
      if #available(iOS 27, *) {
        guard try await session.activate(options: []) else { return false }
      } else {
        try session.setActive(true)
      }
      switch mode {
      case .playback(let file, let finished):
        let audio = try AVAudioPlayer(contentsOf: file.url)
        delegate = PlaybackDelegate(finished)
        audio.delegate = delegate
        audioFile = file
        player = audio
        return audio.play()
      case .recording(let url):
        let audio = try AVAudioRecorder(
          url: url,
          settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
          ])
        recorder = audio
        return audio.record(forDuration: 120)
      case .inactive: return true
      }
    } catch {
      return false
    }
  }
}

@MainActor
final class ChatMediaController: NSObject, UIDocumentPickerDelegate, QLPreviewControllerDataSource,
  @preconcurrency QLPreviewControllerDelegate
{
  private weak var host: ChatViewController?
  private var recordingURL: URL?
  private var timer: Task<Void, Never>?
  private var pending = false
  private var activatingRecording = false
  let assets: ChatMediaAssets
  private var previewFile: ChatMediaFile?
  private var downloadID: UUID?
  private var playbackID: UUID?
  private(set) var playingKey: String?
  var onPlaybackChange: ((String?) -> Void)?
  var recording: Bool { recordingURL != nil }
  var onRecordingChange: (() -> Void)?
  init(_ host: ChatViewController) {
    assets = ChatMediaAssets(host.store)
    self.host = host
    super.init()
    for event in [
      UIApplication.willResignActiveNotification, AVAudioSession.interruptionNotification,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(interrupted), name: event, object: nil)
    }
  }
  @objc nonisolated private func interrupted() {
    Task { @MainActor in
      self.cancelRecording()
      self.stopPlayback()
    }
  }
  func pickFile() {
    guard !recording else { return }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data])
    picker.delegate = self
    host?.present(picker, animated: true)
  }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
  {
    if let host, let url = urls.first { host.store.sendFile(url, in: host.id) }
  }
  func toggleRecording() {
    if recording {
      finish()
      return
    }
    guard !pending else { return }
    stopPlayback()
    pending = true
    Task { [weak self] in
      let allowed = await AVAudioApplication.requestRecordPermission()
      guard let self else { return }
      defer { pending = false }
      guard let host, host.viewIfLoaded?.window != nil else { return }
      guard allowed else {
        host.store.notice = tr("ui.allowMicrophoneAccessInSettings")
        return
      }
      guard UIApplication.shared.applicationState == .active else { return }
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(
        tr("ui.voiceArgM4a", String(describing: UUID().uuidString)))
      activatingRecording = true
      let active = await ChatAudioSession.transition(to: .recording(url)).value
      guard activatingRecording else {
        try? FileManager.default.removeItem(at: url)
        return
      }
      activatingRecording = false
      guard active else {
        _ = await ChatAudioSession.transition(to: .inactive).value
        try? FileManager.default.removeItem(at: url)
        host.store.notice = tr("ui.couldNotRecordAudio")
        return
      }
      recordingURL = url
      onRecordingChange?()
      timer = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(120)) } catch { return }
        self?.finish()
      }
    }
  }
  func cancelRecording() {
    if activatingRecording {
      activatingRecording = false
      ChatAudioSession.transition(to: .inactive)
    }
    stopRecording(send: false)
  }
  private func finish() { stopRecording(send: true) }
  private func stopRecording(send: Bool) {
    guard let url = recordingURL else { return }
    timer?.cancel()
    recordingURL = nil
    let stopping = ChatAudioSession.transition(to: .inactive)
    onRecordingChange?()
    Task { [weak self] in
      _ = await stopping.value
      guard send, let host = self?.host, host.viewIfLoaded?.window != nil,
        host.presentedViewController == nil
      else {
        try? FileManager.default.removeItem(at: url)
        return
      }
      self?.confirmSend(url, from: host)
    }
  }
  private func confirmSend(_ url: URL, from host: ChatViewController) {
    let dialog = UIAlertController(title: tr("ui.sendThisVoiceMessage"), message: nil, preferredStyle: .alert)
    dialog.addAction(
      UIAlertAction(title: tr("ui.cancel"), style: .cancel) { _ in
        try? FileManager.default.removeItem(at: url)
      })
    dialog.addAction(
      UIAlertAction(title: tr("ui.send"), style: .default) { [weak host] _ in
        if let host { host.store.sendFile(url, in: host.id, temporary: true) }
      })
    host.present(dialog, animated: true)
  }
  func stopPlayback() {
    downloadID = nil
    guard playbackID != nil else { return }
    playbackID = nil
    playingKey = nil
    ChatAudioSession.transition(to: .inactive)
    onPlaybackChange?(nil)
  }

  private func play(_ file: ChatMediaFile, key: String) {
    let id = UUID()
    playbackID = id
    let start = ChatAudioSession.transition(
      to: .playback(file) { [weak self] in
        guard self?.playbackID == id else { return }
        self?.stopPlayback()
      })
    Task { [weak self] in
      let playing = await start.value
      guard let self, playbackID == id else { return }
      guard playing else {
        stopPlayback()
        host?.store.notice = tr("ui.unableToPlayAudio")
        return
      }
      playingKey = key
      onPlaybackChange?(key)
    }
  }

  func preview(_ interaction: MessageInteraction) {
    guard host != nil, !recording, !pending, let file = interaction.attachment else { return }
    if playingKey == file.key {
      stopPlayback()
      return
    }
    guard downloadID == nil else { return }
    stopPlayback()
    if case .video = interaction {
      guard let host, host.presentedViewController == nil,
        let player = host.store.videoPlayer(key: file.key, name: file.name, size: file.size)
      else { return }
      let screen = AVPlayerViewController()
      screen.player = player
      host.present(screen, animated: true) { player.play() }
      return
    }
    let id = UUID()
    downloadID = id
    assets.fetch(file) { [weak self] asset in
      guard let self, self.downloadID == id else { return }
      self.downloadID = nil
      guard let host = self.host, host.viewIfLoaded?.window != nil,
        host.presentedViewController == nil
      else { return }
      guard let asset else {
        host.store.notice = tr("ui.downloadFailed")
        return
      }
      switch interaction {
      case .audio:
        play(asset, key: file.key)
      case .image:
        downloadID = id
        Task { [weak self] in
          let image = await asset.image(maxPixels: 4096)
          guard let self, self.downloadID == id else { return }
          self.downloadID = nil
          guard let host = self.host, host.presentedViewController == nil else { return }
          guard let image else {
            host.store.notice = tr("ui.cannotReadThisImageChooseAnother")
            return
          }
          host.present(MessagePreviewController(image: UIImage(cgImage: image)), animated: true)
        }
      default:
        previewFile = asset
        let preview = QLPreviewController()
        preview.dataSource = self
        preview.delegate = self
        host.present(preview, animated: true)
      }
    }
  }
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
    previewFile == nil ? 0 : 1
  }
  func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
    -> QLPreviewItem
  { previewFile!.url as NSURL }
  func previewControllerDidDismiss(_ controller: QLPreviewController) {
    previewFile = nil
  }
}
