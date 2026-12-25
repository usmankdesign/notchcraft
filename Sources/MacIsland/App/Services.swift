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
    let connections = DeviceConnections()
    let power = PowerAlerts()
    let meeting: MeetingCopilot
    let mirror: NotificationMirror
    let spectrum = AudioSpectrum()
    let aiUsage = AIUsage()
    let lyrics: LyricsService
    let dictation = Dictation()
    let updater = Updater()
    let search = SpotlightSearch()
    let airDrop: AirDropRequests
    let activityFocus = ActivityFocus()
    let coding = CodingSessions()
    let health: HealthTracker
    let pulls: PullRequests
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
        lyrics = LyricsService(settings: settings)
        airDrop = AirDropRequests(settings: settings)
        meeting = MeetingCopilot(settings: settings, calendar: calendar)
        health = HealthTracker(settings: settings)
        pulls = PullRequests(settings: settings)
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
        airDrop.start()
        meeting.start()
        health.start()
        pulls.start()
        AirPodsModel.warmUp()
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
        system.onPluggedIn = { [power] battery in
            power.charging(level: battery.level)
        }
        events.onNotice = { title, detail, symbol, tint, style, image, file in
            notices.show(title, detail: detail, symbol: symbol, tint: tint, style: style, image: image, fileURL: file, seconds: style == .banner ? 4 : 2)
        }
        events.onDevice = { [connections] name, symbol in
            connections.show(name: name, symbol: symbol)
        }
        activities.onDevice = { [connections] name, symbol, battery in
            connections.show(name: name, symbol: symbol, battery: battery)
        }
        activities.onNotice = { title, detail, symbol, tint, style, image in
            // Device banners (a keyboard or mouse connecting) are interruptions; quick compact ones are not.
            notices.show(title, detail: detail, symbol: symbol, tint: tint, style: style, image: image, kind: style == .banner ? .interruption : .system, seconds: style == .banner ? 4 : 1.6)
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
        weather.refreshIfNeeded()
        mirror.start()
        clipboard.onCopy = { text in
            guard settingsRef.openOnCopy else { return }
            let preview = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            notices.show("Copied", detail: String(preview.prefix(60)), symbol: "doc.on.doc.fill", tint: .accent, seconds: 1.8)
        }
        // Every app's notifications show like the Dynamic Island's: the app's icon on the left,
        // something about it on the right, one line of it under the camera.
        var recentByApp: [String: [Date]] = [:]
        mirror.onNotification = { item in
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            let appName = ActivityCenter.appName(item.bundleID) ?? ""
            let title = item.title.isEmpty ? appName : item.title
            let detail = [item.subtitle, item.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            let now = Date()
            var stamps = (recentByApp[item.bundleID] ?? []).filter { now.timeIntervalSince($0) < 60 }
            stamps.append(now)
            recentByApp[item.bundleID] = stamps
            notices.show(title, detail: detail.isEmpty ? appName : detail, symbol: "bell.fill", tint: .white, style: .app, image: icon, appURL: url, kind: .interruption, source: appName.isEmpty ? nil : appName, bundleID: item.bundleID, count: stamps.count, seconds: 5)
        }
        health.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .mint, style: .banner, kind: .interruption, seconds: 6)
        }
        pulls.onNotice = { title, detail, symbol, tint, url in
            notices.show(title, detail: detail, symbol: symbol, tint: tint, style: .banner, appURL: url, kind: .interruption, seconds: 6)
        }
        batteries.onLowBattery = { device, level in
            guard settingsRef.deviceBatteryAlerts else { return }
            notices.show("\(device.name) is low", detail: "\(level)% left", symbol: device.symbol, tint: .red, style: .banner, seconds: 5)
        }
        media.onTrackChange = { track, artwork in
            guard settingsRef.trackChangePeek else { return }
            notices.show(track.title, detail: track.artist, symbol: "music.note", tint: .accent, style: .app, image: artwork, kind: .interruption,
                         source: track.appName, bundleID: track.bundleID, isMedia: true, seconds: 3)
        }
        let activities = self.activities
        let focus = self.focus
        // Quiet time: other apps' interruptions wait while a focus session, a call or a full-screen app is on.
        notices.quietCheck = {
            if settingsRef.quietDuringCalls, activities.activities.contains(where: { $0.source == .call && $0.priority >= 80 }) { return "On a call" }
            if settingsRef.quietDuringFocus, focus.isRunning { return "Focus" }
            if settingsRef.quietInFullScreen, FullScreen.isFrontmostFullScreen() { return "Full screen" }
            return nil
        }
        notices.summarizeHeld = { settingsRef.quietSummary }
        let calendar = self.calendar
        activities.nextEventText = {
            guard let next = calendar.events.first(where: { $0.start > Date() }) else { return nil }
            let minutes = Int((next.start.timeIntervalSinceNow / 60).rounded(.up))
            guard minutes <= 120 else { return nil }
            let title = next.title.count > 22 ? String(next.title.prefix(21)) + "…" : next.title
            return minutes < 60 ? "\(title) in \(minutes)m" : "\(title) at \(next.start.formatted(date: .omitted, time: .shortened))"
        }
        agents.onActivity = { [weak self] fields in
            guard self?.settings.externalActivities ?? false else { return "live activities from other apps are off in Settings" }
            return activities.apply(fields)
        }
        let shelf = self.shelf
        events.onNewFile = { url in shelf.add([url]) }
        activities.onAirDropFile = { url in shelf.add([url]) }
        system.onLowBattery = { [power] battery in
            power.low(level: battery.level)
        }

        // The live wave listens only while real music is playing and the notch can show it.
        Publishers.CombineLatest3(media.$isSettledPlaying, settings.$liveAudioLevels, settings.$mediaActivityEnabled)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] playing, live, shown in self?.spectrum.setRunning(playing && live && shown) }
            .store(in: &cancellables)

        Publishers.CombineLatest(media.$nowPlaying, settings.$lyricsEnabled)
            .sink { [weak self] track, _ in self?.lyrics.update(for: track) }
            .store(in: &cancellables)

        updater.onAvailable = { _ in
            notices.show("Update available", detail: "Click to update MacIsland in place", symbol: "arrow.down.circle.fill",
                          tint: .blue, style: .banner, appURL: URL(string: "macisland://update"), seconds: 8)
        }
        updater.start()
        aiUsage.cursorAllowed = { [weak settings] in settings?.cursorUsage ?? false }
        settings.$homeWidgets
            .map { $0.contains(.aiUsage) }
            .removeDuplicates()
            .sink { [weak self] shown in shown ? self?.aiUsage.start() : self?.aiUsage.stop() }
            .store(in: &cancellables)

        dictation.onActivity = { [weak activities] text, started in
            guard let activities else { return }
            if let text {
                activities.upsert(AppActivity(id: "dictation", source: .external, bundleID: nil, title: "Dictation", subtitle: text,
                                              symbol: "mic.fill", tint: .red, startedAt: started, priority: 95))
            } else {
                activities.end("dictation")
            }
        }
        dictation.onNotice = { title, detail, symbol in
            notices.show(title, detail: detail, symbol: symbol, tint: .red, style: .banner, seconds: 4)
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
