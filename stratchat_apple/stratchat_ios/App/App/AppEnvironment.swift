import StratChatAppleShared
import UIKit

enum StratChatServerConfig {
  static let productionURL: String =
    (Bundle.main.object(forInfoDictionaryKey: "STRATCHAT_API_URL") as? String)
    ?? "https://stratchat.app"

  #if DEBUG
    static let localURL: String = "http://\(BuildLAN.host):5173"
    static let defaultURL: String = localURL
  #else
    static let defaultURL: String = productionURL
  #endif
}

@MainActor
final class AppEnvironment {
  let services: ServiceContainer
  var store: StratChatStore { services.store }
  init(services: ServiceContainer = ServiceContainer()) {
    self.services = services
  }
}
