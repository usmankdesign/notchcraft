import AppKit
import Combine

/// Every service the notch panels read from. Created once and shared by all displays.
@MainActor
final class Services {
    let settings: SettingsStore
    let media: MediaController
    let calendar: CalendarService
    let shelf: ShelfStore
    let agents: AgentServer
    let focus: FocusTimer
    let timers: QuickTimers
    let clipboard: ClipboardHistory
    let notes: NotesStore
    let launch: LaunchStore
    let system: SystemMonitor
    let notices: NoticeCenter
    let events: SystemEvents
    let activities: ActivityCenter
    let stats = SystemStats()
    let weather = WeatherService()
    let toggles = QuickToggles()
    let shortcuts = ShortcutsStore()
    let reminders = RemindersStore()
    let batteries = DeviceBatteries()
    let mirror: NotificationMirror
    var camera: CameraController { AppCamera.shared }

    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = SettingsStore()
        self.settings = settings
        media = MediaController(settings: settings)
        calendar = CalendarService()
        shelf = ShelfStore(settings: settings)
        agents = AgentServer(settings: settings)
        focus = FocusTimer(settings: settings)
        timers = QuickTimers()
        clipboard = ClipboardHistory()
        notes = NotesStore()
        launch = LaunchStore()
        system = SystemMonitor(settings: settings)
        notices = NoticeCenter()
        events = SystemEvents(settings: settings)
        activities = ActivityCenter(settings: settings)
        mirror = NotificationMirror(settings: settings)
    }

    func start() {
        media.start()
        calendar.start()
        shelf.load()
        notes.load()
        launch.load()
        system.start()
        events.start()
        activities.start()
        clipboard.setEnabled(settings.clipboardEnabled)
        if settings.agentServerEnabled {
            agents.start(port: settings.agentPort)
        }

        let notices = self.notices
        agents.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .mint, style: .banner, seconds: 5)
        }
        shelf.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .accent, seconds: 4)
        }
        timers.onFinish = { countdown in
            notices.show("Timer done", detail: countdown.label, symbol: "timer", tint: .orange, style: .banner, seconds: 6)
        }
        system.onPluggedIn = { battery in
            notices.show("Charging", detail: "\(battery.level)%", symbol: "battery.100percent.bolt", tint: .mint, style: .banner, battery: battery.level, seconds: 3)
        }
        events.onNotice = { title, detail, symbol, tint, style, image, file in
            notices.show(title, detail: detail, symbol: symbol, tint: tint, style: style, image: image, fileURL: file, seconds: style == .banner ? 4 : 2)
        }
        activities.onNotice = { title, detail, symbol, tint, style, image in
            notices.show(title, detail: detail, symbol: symbol, tint: tint, style: style, image: image, seconds: style == .banner ? 4 : 1.6)
        }
        toggles.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .accent, seconds: 2)
        }
        shortcuts.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .mint, seconds: 2.5)
        }
        let settingsRef = settings
        shortcuts.reload()
        if settings.remindersSync { reminders.start() }
        batteries.start()
        mirror.start()
        clipboard.onCopy = { text in
            guard settingsRef.openOnCopy else { return }
            let preview = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            notices.show("Copied", detail: String(preview.prefix(60)), symbol: "doc.on.doc.fill", tint: .accent, seconds: 1.8)
        }
        mirror.onNotification = { item in
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            let appName = ActivityCenter.appName(item.bundleID) ?? ""
            let title = item.title.isEmpty ? appName : item.title
            let detail = [item.subtitle, item.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            notices.show(title, detail: detail.isEmpty ? appName : detail, symbol: "bell.fill", tint: .white, style: .banner, image: icon, appURL: url, seconds: 5)
        }
        batteries.onLowBattery = { device, level in
            guard settingsRef.deviceBatteryAlerts else { return }
            notices.show("\(device.name) is low", detail: "\(level)% left", symbol: device.symbol, tint: .red, style: .banner, seconds: 5)
        }
        media.onTrackChange = { track, artwork in
            guard settingsRef.trackChangePeek else { return }
            notices.show(track.title, detail: track.artist, symbol: "music.note", tint: .accent, style: .banner, image: artwork, seconds: 2.5)
        }
        let activities = self.activities
        agents.onActivity = { [weak self] fields in
            guard self?.settings.externalActivities ?? false else { return "live activities from other apps are off in Settings" }
            return activities.apply(fields)
        }
        let shelf = self.shelf
        events.onNewFile = { url in shelf.add([url]) }
        system.onLowBattery = { battery in
            notices.show("Low Battery", detail: "\(battery.level)%", symbol: "battery.25percent", tint: .red, style: .banner, battery: battery.level, seconds: 5)
        }

        settings.$clipboardEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] enabled in self?.clipboard.setEnabled(enabled) }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$agentServerEnabled, settings.$agentPort)
            .dropFirst()
            .removeDuplicates(by: { $0.0 == $1.0 && $0.1 == $1.1 })
            .sink { [weak self] enabled, port in
                guard let self else { return }
                if enabled { self.agents.start(port: port) } else { self.agents.stop() }
            }
            .store(in: &cancellables)
    }

    func stop() {
        agents.stop()
        media.stop()
        system.stop()
        events.stop()
        activities.stop()
        batteries.stop()
        mirror.stop()
        camera.stop()
        clipboard.setEnabled(false)
    }

    /// The panel that suits the frontmost app, when context modes are on.
    func contextTab() -> NotchTab? {
        guard settings.contextModesEnabled,
              let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let rule = settings.contextRules.first(where: { $0.bundleID == bundleID }),
              settings.tabs.contains(rule.tab)
        else { return nil }
        return rule.tab
    }
}
