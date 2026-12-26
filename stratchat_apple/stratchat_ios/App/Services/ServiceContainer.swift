import StratChatAppleShared
import UIKit

@MainActor
final class ServiceContainer {
  let store: StratChatStore
  init(
    store: StratChatStore = StratChatStore(
      apiBaseURL: StratChatServerConfig.defaultURL, platform: "ios",
      deviceName: UIDevice.current.name)
  ) {
    self.store = store
  }
}
