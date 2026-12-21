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
    private var hotKey: EventHotKeyRef?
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

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildControllers() }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: .lintelOpenSettings, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSettings() }
        })

        services.settings.$showOnAllDisplays
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildControllers() }
            .store(in: &cancellables)

        services.agents.onNewRequest = { [weak self] _ in
            self?.primary?.presentAgentRequest()
        }
        services.agents.onQueueEmptied = { [weak self] in
            self?.controllers.forEach { $0.releaseAgentPin() }
        }
        services.focus.onFinish = { [weak self] in
            self?.primary?.present(tab: .focus, autoCloseAfter: 6)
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
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Lintel")
        item.button?.toolTip = "Lintel"

        let menu = NSMenu()
        let open = ActionMenuItem("Open Lintel", key: " ") { [weak self] in self?.toggleFromHotKey() }
        open.keyEquivalentModifierMask = [.option]
        menu.addItem(open)
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit Lintel", key: "q") { NSApp.terminate(nil) })
        item.menu = menu
        statusItem = item
    }

    private func showSettings() {
        settingsWindow.show()
    }
}

extension Notification.Name {
    static let lintelOpenSettings = Notification.Name("app.lintel.openSettings")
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
