import AppKit
import Carbon
import Combine

/// Owns the app's long-lived objects: services, one notch per display, the menu bar item,
/// the global hotkey and the settings window.
@MainActor
final class AppCoordinator {
    let services = Services()

    private var controllers: [NotchController] = []
    private let mouse = MouseTracker()
    private var statusItem: NSStatusItem?
    private lazy var settingsWindow = SettingsWindowController(services: services)
    private lazy var lockScreen = LockScreenController(services: services)
    private var hotKey: EventHotKeyRef?
    private var searchHotKey: EventHotKeyRef?
    private var observers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    func start() {
        services.start()
        rebuildControllers()

        mouse.onUpdate = { [weak self] point, fileDragging in
            self?.controllers.forEach { $0.handleMouse(at: point, fileDragging: fileDragging) }
        }
        mouse.start()

        installStatusItem()

        hotKey = HotKeyCenter.register(id: 1, keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            self?.toggleFromHotKey()
        }
        // ⌘⇧Space: Spotlight in the notch.
        searchHotKey = HotKeyCenter.register(id: 2, keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey)) { [weak self] in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            let target = self.controllers.first(where: { $0.screen.frame.contains(point) }) ?? self.primary
            target?.openSearch()
        }
        registerTabShortcuts()
        registerExtraShortcuts()
        WindowManager.trackFrontmostApp()
        lockScreen.start()
        observers.append(NotificationCenter.default.addObserver(forName: .macislandPreviewLockScreen, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lockScreen.preview() }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildControllers() }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: .macislandOpenSettings, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSettings() }
        })

        services.settings.$tabShortcuts
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.registerTabShortcuts() } }
            .store(in: &cancellables)

        Publishers.CombineLatest(services.settings.$dictationEnabled, services.settings.$windowHotkeys)
            .dropFirst()
            .sink { [weak self] _, _ in DispatchQueue.main.async { self?.registerExtraShortcuts() } }
            .store(in: &cancellables)

        services.settings.$showOnAllDisplays
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildControllers() }
            .store(in: &cancellables)

        services.agents.onNewRequest = { [weak self] _ in
            if self?.services.settings.agentSound == true { NSSound(named: "Glass")?.play() }
            self?.primary?.presentAgentRequest()
        }
        services.agents.onQueueEmptied = { [weak self] in
            self?.controllers.forEach { $0.releaseAgentPin() }
        }
        services.focus.onFinish = { [weak self] phase in
            guard let self else { return }
            let title = phase == .focus ? "Focus session done" : "Break's over"
            let detail = phase == .focus ? "Time for a break" : "Back to it"
            self.services.notices.show(title, detail: detail, symbol: phase == .focus ? "checkmark.seal.fill" : "brain.head.profile", tint: .mint, style: .banner, seconds: 6)
        }
    }

    func stop() {
        mouse.stop()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        controllers.forEach { $0.tearDown() }
        services.stop()
    }

    // MARK: Displays

    private func rebuildControllers() {
        controllers.forEach { $0.tearDown() }
        let screens: [NSScreen]
        if services.settings.showOnAllDisplays {
            screens = NSScreen.screens
        } else {
            screens = [Self.preferredScreen()].compactMap { $0 }
        }
        controllers = screens.map { NotchController(screen: $0, services: services) }
    }

    /// The built-in display with a notch if there is one, otherwise the main display.
    private static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private var primary: NotchController? {
        controllers.first(where: { $0.vm.geometry.hasHardwareNotch }) ?? controllers.first
    }

    private func toggleFromHotKey() {
        let point = NSEvent.mouseLocation
        let target = controllers.first(where: { $0.screen.frame.contains(point) }) ?? primary
        target?.toggleFromKeyboard()
    }

    // MARK: Menu bar

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "MacIsland")
        item.button?.toolTip = "MacIsland"

        let menu = NSMenu()
        let open = ActionMenuItem("Open MacIsland", key: " ") { [weak self] in self?.toggleFromHotKey() }
        open.keyEquivalentModifierMask = [.option]
        menu.addItem(open)
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit MacIsland", key: "q") { NSApp.terminate(nil) })
        item.menu = menu
        statusItem = item
    }

    private func showSettings() {
        settingsWindow.show()
    }

    /// ⌥⇧Space starts and stops dictation; ⌃⌥ with an arrow, Return or C moves the front window.
    private var extraHotKeys: [EventHotKeyRef] = []

    private func registerExtraShortcuts() {
        extraHotKeys.forEach { UnregisterEventHotKey($0) }
        extraHotKeys.removeAll()
        let settings = services.settings
        if settings.dictationEnabled,
           let ref = HotKeyCenter.register(id: 30, keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey), action: { [weak self] in
               self?.services.dictation.toggle()
           }) {
            extraHotKeys.append(ref)
        }
        guard settings.windowHotkeys else { return }
        let windowKeys: [(Int, WindowManager.Action)] = [
            (kVK_LeftArrow, .leftHalf), (kVK_RightArrow, .rightHalf), (kVK_UpArrow, .topHalf),
            (kVK_DownArrow, .bottomHalf), (kVK_Return, .maximize), (kVK_ANSI_C, .center),
            (kVK_ANSI_D, .leftThird), (kVK_ANSI_F, .middleThird), (kVK_ANSI_G, .rightThird),
        ]
        for (index, entry) in windowKeys.enumerated() {
            let action = entry.1
            if let ref = HotKeyCenter.register(id: UInt32(40 + index), keyCode: UInt32(entry.0), modifiers: UInt32(controlKey | optionKey), action: {
                WindowManager.perform(action)
            }) {
                extraHotKeys.append(ref)
            }
        }
    }

    /// ⌃⌘1 to ⌃⌘9 open the panels in their order, from any app.
    private var tabHotKeys: [EventHotKeyRef] = []

    private func registerTabShortcuts() {
        tabHotKeys.forEach { UnregisterEventHotKey($0) }
        tabHotKeys.removeAll()
        guard services.settings.tabShortcuts else { return }
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (index, key) in keys.enumerated() {
            let ref = HotKeyCenter.register(id: UInt32(100 + index), keyCode: UInt32(key), modifiers: UInt32(controlKey | cmdKey)) { [weak self] in
                guard let self else { return }
                let tabs = self.services.settings.tabs
                guard index < tabs.count else { return }
                self.controllers.first?.open(tab: tabs[index], pin: false)
            }
            if let ref { tabHotKeys.append(ref) }
        }
    }

    func handle(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        var fields: [String: Any] = [:]
        for item in components.queryItems ?? [] { fields[item.name] = item.value ?? "" }
        switch url.host {
        case "activity":
            guard services.settings.externalActivities else { return }
            _ = services.activities.apply(fields)
        case "notify":
            if let title = fields["title"] as? String {
                services.notices.show(title, detail: fields["detail"] as? String, symbol: fields["symbol"] as? String ?? "bell.fill", tint: .accent, style: .banner, seconds: 5)
            }
        case "update":
            services.updater.update()
        case "meeting-start":
            services.meeting.begin()
        case "meeting-stop":
            services.meeting.end()
        case "device-preview":
            services.connections.show(name: "AirPods Pro", symbol: "airpodspro", battery: 82)
        case "airdrop-preview":
            services.airDrop.preview()
        case "search":
            controllers.first?.openSearch()
            if let q = fields["q"] as? String { services.search.query = q }
        case "snapshot":
            let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("macisland-snapshots")
            if let controller = controllers.first {
                Task { await controller.snapshot(to: folder) }
            }
        case "open":
            let tab = (fields["tab"] as? String).flatMap(NotchTab.init(rawValue:))
            controllers.first?.open(tab: tab, pin: false)
        default:
            break
        }
    }
}

extension Notification.Name {
    static let macislandOpenSettings = Notification.Name("app.macisland.openSettings")
    static let macislandShowPane = Notification.Name("app.macisland.showPane")
    static let macislandPreviewLockScreen = Notification.Name("app.macisland.previewLockScreen")
}

/// An NSMenuItem that runs a closure, so menus don't need an Objective-C target.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func fire() {
        handler()
    }

}
