import Foundation
import StratChatCoreFFI

/// Thin Swift 6 wrapper over C++20 `stratchat_core` shared by `stratchat_ios` and `stratchat_mac`.
public final class StratChatEngineBridge: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let onEvent: @Sendable (String) -> Void

    public init?(configJSON: String, onEvent: @escaping @Sendable (String) -> Void) {
        self.onEvent = onEvent
        let userdata = Unmanaged.passUnretained(self).toOpaque()
        let callback: StratChatOwnedEventCallback = { rawPtr, ctx in
            guard let rawPtr, let ctx else { return }
            defer { stratchat_free_string(rawPtr) }
            let bridge = Unmanaged<StratChatEngineBridge>.fromOpaque(ctx).takeUnretainedValue()
            let json = String(cString: rawPtr)
            bridge.onEvent(json)
        }
        guard let ptr = stratchat_create_owned(configJSON, callback, userdata) else {
            return nil
        }
        self.handle = ptr
    }

    deinit {
        if let handle {
            stratchat_destroy(handle)
        }
    }

    public func start() {
        guard let handle else { return }
        stratchat_start(handle)
    }

    public func stop() {
        guard let handle else { return }
        stratchat_stop(handle)
    }

    public func dispatch(_ commandJSON: String) {
        guard let handle else { return }
        stratchat_dispatch(handle, commandJSON)
    }

    public func snapshotJSON() -> String {
        guard let handle, let raw = stratchat_get_snapshot(handle) else { return "{}" }
        defer { stratchat_free_string(raw) }
        return String(cString: raw)
    }

    public func notifyNetworkChanged() {
        guard let handle else { return }
        stratchat_notify_network_changed(handle)
    }

    public func setForeground(_ foreground: Bool) {
        guard let handle else { return }
        stratchat_set_foreground(handle, foreground)
    }
}
