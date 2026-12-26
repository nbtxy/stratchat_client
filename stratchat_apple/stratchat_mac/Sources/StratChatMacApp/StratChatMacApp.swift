import AppKit
import Observation
import ServiceManagement
import StratChatAppleShared
import SwiftUI
import UserNotifications

enum StratChatMacServerConfig {
    static let productionURL: String =
        (Bundle.main.object(forInfoDictionaryKey: "STRATCHAT_API_URL") as? String)
        ?? "https://stratchat.app"

    #if DEBUG
        static let localURL: String =
            ProcessInfo.processInfo.environment["STRATCHAT_API_URL"] ?? "http://127.0.0.1:5173"
        static let defaultURL: String = localURL
    #else
        static let defaultURL: String = productionURL
    #endif
}

@Observable
@MainActor
final class LaunchAtLoginManager {
    private(set) var isEnabled: Bool = false
    private(set) var statusNote: String?

    init() {
        refresh()
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        statusNote = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            statusNote = error.localizedDescription
        }
        refresh()
    }
}

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    weak var store: StratChatStore?
    func application(
        _ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
            store?.registerAPNs(token: token, env: "sandbox")
        #else
            store?.registerAPNs(token: token)
        #endif
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = response.notification.request.content.userInfo.compactMapValues { $0 as? String }
        let info = Dictionary(uniqueKeysWithValues: route.map { (String(describing: $0.key), $0.value) })
        Task { @MainActor in
            self.showMainWindow()
            self.store?.handleNotification(info)
        }
        completionHandler()
    }

    func registerPush(_ store: StratChatStore) {
        self.store = store
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted { Task { @MainActor in NSApplication.shared.registerForRemoteNotifications() } }
        }
    }

    weak var mainWindow: NSWindow?
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func attachMainWindow(_ window: NSWindow) {
        if mainWindow !== window {
            mainWindow = window
            window.delegate = self
            window.isReleasedWhenClosed = false
        }
    }

    func showMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let win = mainWindow ?? NSApplication.shared.windows.first(where: { $0.canBecomeMain }) {
            win.makeKeyAndOrderFront(nil)
            if win.isMiniaturized {
                win.deminiaturize(nil)
            }
        }
    }

    func quitApp() {
        isQuitting = true
        NSApplication.shared.terminate(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isQuitting { return true }
        sender.orderOut(nil)
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isQuitting = true
        return .terminateNow
    }
}

private struct MacWindowAccessor: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onWindow(window)
            }
        }
    }
}

@main
struct StratChatMacApp: App {
    @Environment(\.scenePhase) private var phase
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @State private var store = StratChatStore(
        apiBaseURL: StratChatMacServerConfig.defaultURL,
        platform: "macos",
        deviceName: Host.current().localizedName ?? "Mac"
    )
    @State private var launchAtLogin = LaunchAtLoginManager()
    #if DEBUG
        @State private var showingDebugPanel = false
    #endif

    var body: some Scene {
        let language = store.effectiveLanguage
        WindowGroup("StratChat") {
            #if DEBUG
                MacRootView(store: store, showingDebugPanel: $showingDebugPanel)
                    .environment(\.locale, Locale(identifier: language.rawValue))
                    .id(language)
                    .frame(minWidth: 880, minHeight: 580)
                    .background(MacWindowAccessor { appDelegate.attachMainWindow($0) })
                    .onAppear { appDelegate.registerPush(store) }
                    .onChange(of: phase, initial: true) { _, newPhase in store.setForeground(newPhase == .active) }
                    .onOpenURL { url in
                        appDelegate.showMainWindow()
                        store.handleUniversalLink(url)
                    }
                    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                        if let url = activity.webpageURL {
                            appDelegate.showMainWindow()
                            store.handleUniversalLink(url)
                        }
                    }
                    .sheet(isPresented: $showingDebugPanel) {
                        DebugPanelView(
                            store: store,
                            productionURL: StratChatMacServerConfig.productionURL,
                            localURL: StratChatMacServerConfig.localURL,
                            localLabel: tr("ui.localServerThisMac"),
                            close: { showingDebugPanel = false }
                        )
                    }
            #else
                MacRootView(store: store)
                    .environment(\.locale, Locale(identifier: language.rawValue))
                    .id(language)
                    .frame(minWidth: 880, minHeight: 580)
                    .background(MacWindowAccessor { appDelegate.attachMainWindow($0) })
                    .onAppear { appDelegate.registerPush(store) }
                    .onChange(of: phase, initial: true) { _, newPhase in store.setForeground(newPhase == .active) }
                    .onOpenURL { url in
                        appDelegate.showMainWindow()
                        store.handleUniversalLink(url)
                    }
                    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                        if let url = activity.webpageURL {
                            appDelegate.showMainWindow()
                            store.handleUniversalLink(url)
                        }
                    }
            #endif
        }
        .defaultSize(width: 1120, height: 680)
        #if DEBUG
            .commands {
                CommandMenu(tr("ui.debug")) {
                    Button(tr("ui.switchServerDebug")) {
                        appDelegate.showMainWindow()
                        showingDebugPanel = true
                    }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                }
            }
        #endif

        MenuBarExtra {
            Button(tr("ui.openStratchat")) {
                appDelegate.showMainWindow()
            }

            Divider()

            Toggle(
                tr("ui.openAtLogin"),
                isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                )
            )

            #if DEBUG
                Divider()
                Text(tr("ui.serverArg", store.apiBaseURL))
                Button(tr("ui.debugSwitchServer")) {
                    appDelegate.showMainWindow()
                    showingDebugPanel = true
                }
            #endif

            Divider()

            Button(tr("ui.quitStratchat")) {
                appDelegate.quitApp()
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            MenuBarTrayLabel()
        }
    }
}

private struct MenuBarTrayLabel: View {
    var body: some View {
        HStack(spacing: 3) {
            if let img = Self.loadTrayIcon() {
                Image(nsImage: img)
            } else {
                Image(systemName: "bubble.left.and.bubble.right")
            }
        }
    }

    private static func loadTrayIcon() -> NSImage? {
        let img: NSImage?
        if let named = NSImage(named: NSImage.Name("TrayIcon")) {
            img = named
        } else if let url = Bundle.main.url(forResource: "TrayIcon", withExtension: "png") {
            img = NSImage(contentsOf: url)
        } else {
            img = nil
        }
        img?.isTemplate = true
        img?.size = NSSize(width: 18, height: 18)
        return img
    }
}

struct MacRootView: View {
    @Bindable var store: StratChatStore
    #if DEBUG
        @Binding var showingDebugPanel: Bool
    #endif
    var body: some View {
        switch WorkspaceViewModel(store).root {
        case .login:
            LoginView(store: store)
                #if DEBUG
                    .toolbar {
                        ToolbarItem(placement: .automatic) {
                            debugToolbarButton
                        }
                    }
                #endif
        case .profile:
            ProfileSetupView(store: store)
                #if DEBUG
                    .toolbar {
                        ToolbarItem(placement: .automatic) {
                            debugToolbarButton
                        }
                    }
                #endif
        case .workspace:
            #if DEBUG
                WorkspaceView(store: store, debug: { showingDebugPanel = true })
            #else
                WorkspaceView(store: store)
            #endif
        }
    }

    #if DEBUG
        private var debugToolbarButton: some View {
            Button {
                showingDebugPanel = true
            } label: {
                Label(tr("ui.debug"), systemImage: "ladybug.fill")
            }
            .help(tr("ui.switchServerArg", store.apiBaseURL))
        }
    #endif
}
