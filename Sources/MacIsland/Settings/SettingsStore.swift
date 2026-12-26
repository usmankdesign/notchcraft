import Combine
import Foundation
import ServiceManagement

enum NotchTab: String, CaseIterable, Identifiable, Codable, Hashable {
    case home, media, calendar, shelf, agent, timers, notes, mirror, launch, clipboard, system, toggles, translate, shortcuts, prompter, commands, search, meeting, coding, code, health, activities

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .media: "Now Playing"
        case .calendar: "Up Next"
        case .shelf: "Shelf"
        case .agent: "Agents"
        case .timers: "Focus"
        case .notes: "Notes"
        case .mirror: "Mirror"
        case .launch: "Launcher"
        case .clipboard: "Clipboard"
        case .system: "System"
        case .toggles: "Quick Toggles"
        case .translate: "Translate"
        case .shortcuts: "Shortcuts"
        case .prompter: "Prompter"
        case .commands: "Commands"
        case .search: "Search"
        case .meeting: "Meeting"
        case .coding: "AI Coding"
        case .code: "Pull Requests"
        case .health: "Health"
        case .activities: "Live Activities"
        }
    }

    var symbol: String {
        switch self {
        case .home: "square.grid.2x2.fill"
        case .media: "music.note"
        case .calendar: "calendar"
        case .shelf: "tray.full.fill"
        case .agent: "terminal.fill"
        case .timers: "timer"
        case .notes: "note.text"
        case .mirror: "camera.fill"
        case .launch: "square.stack.3d.up.fill"
        case .clipboard: "doc.on.clipboard.fill"
        case .system: "gauge.with.dots.needle.67percent"
        case .toggles: "switch.2"
        case .translate: "translate"
        case .shortcuts: "square.2.layers.3d.fill"
        case .prompter: "text.alignleft"
        case .commands: "command"
        case .search: "magnifyingglass"
        case .meeting: "waveform.badge.mic"
        case .coding: "chevron.left.forwardslash.chevron.right"
        case .code: "arrow.triangle.pull"
        case .health: "heart.fill"
        case .activities: "bolt.fill"
        }
    }

    /// How wide the open notch gets on this panel, before the Size setting scales it.
    var preferredWidth: CGFloat {
        switch self {
        case .home, .launch, .shortcuts, .toggles, .system: 1180
        case .media: 760
        case .mirror: 480
        case .timers: 860
        case .shelf, .notes: 520
        case .clipboard, .prompter, .agent: 560
        case .calendar: 660
        case .translate, .commands: 660
        case .search: 760
        case .meeting: 860
        case .coding, .code: 760
        case .health: 860
        case .activities: 620
        }
    }

    /// Search is taller than the other panels, to list results like Spotlight.
    var preferredHeight: CGFloat? {
        switch self {
        case .search, .meeting: 430
        case .coding: 340
        case .timers: 336
        case .shelf, .system, .launch: 284
        case .code, .health: 300
        default: nil
        }
    }

    /// Search opens from its shortcut or the magnifying glass, not as a tab in the row, and the
    /// panels folded into another one show as that panel's sections.
    static var choosable: [NotchTab] { allCases.filter { $0 != .search && $0.mergedInto == nil } }

    /// Panels that now live inside another, as one of its sections: the parent and the section.
    var mergedInto: (tab: NotchTab, section: String)? {
        switch self {
        case .agent: (.coding, "approvals")
        case .code: (.coding, "pulls")
        case .health: (.timers, "health")
        case .clipboard: (.shelf, "clipboard")
        case .toggles: (.system, "toggles")
        case .shortcuts: (.launch, "shortcuts")
        case .commands: (.launch, "commands")
        case .activities: (.home, "")
        default: nil
        }
    }

    /// The sections a panel shows across its top, with their symbols.
    var sections: [(id: String, title: String, symbol: String)] {
        switch self {
        case .coding: [("sessions", "Sessions", "chevron.left.forwardslash.chevron.right"), ("approvals", "Approvals", "checkmark.shield.fill"), ("pulls", "Pull Requests", "arrow.triangle.pull")]
        case .timers: [("timers", "Timers", "timer"), ("health", "Health", "heart.fill")]
        case .shelf: [("files", "Files", "tray.full.fill"), ("clipboard", "Clipboard", "doc.on.clipboard.fill")]
        case .system: [("stats", "Stats", "gauge.with.dots.needle.67percent"), ("toggles", "Quick Toggles", "switch.2")]
        case .launch: [("apps", "Apps", "square.stack.3d.up.fill"), ("links", "Links", "link"), ("shortcuts", "Shortcuts", "square.2.layers.3d.fill"), ("commands", "Commands", "command")]
        default: []
        }
    }

    static let defaultOrder: [NotchTab] = [.home, .media, .calendar, .meeting, .coding, .timers, .shelf, .notes, .system, .launch, .mirror]
    /// Tabs added after the first release, shown once to people who already set up their tab order.
    static let addedLater: [NotchTab] = [.toggles, .system, .shortcuts, .translate, .prompter]
}

/// The widgets on the Home panel, in the order the person picks in Settings › Widgets.
enum HomeWidget: String, CaseIterable, Identifiable, Codable, Hashable {
    case media, calendar, weather, focus, reminders, glance, system, shortcuts, toggles, aiUsage, lyrics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: "Now Playing"
        case .calendar: "Up Next"
        case .weather: "Weather"
        case .focus: "Focus Timer"
        case .reminders: "Reminders"
        case .glance: "At a Glance"
        case .system: "System"
        case .shortcuts: "Shortcuts"
        case .toggles: "Quick Toggles"
        case .aiUsage: "AI Usage"
        case .lyrics: "Lyrics"
        }
    }

    var detail: String {
        switch self {
        case .media: "Artwork and controls for whatever is playing"
        case .calendar: "Your next event, with a Join button"
        case .weather: "Temperature and conditions where you are"
        case .focus: "Start or pause a focus session"
        case .reminders: "Tick off and add Apple Reminders"
        case .glance: "Shelf files, open to-dos and waiting agents"
        case .system: "CPU, memory and network at a glance"
        case .shortcuts: "Run your pinned Shortcuts"
        case .toggles: "Keep Awake, Dark Mode and Mute Mic"
        case .aiUsage: "Claude Code and Codex limits and when they reset"
        case .lyrics: "Synced lyrics for the song that's playing"
        }
    }

    var symbol: String {
        switch self {
        case .media: "music.note"
        case .calendar: "calendar"
        case .weather: "cloud.sun.fill"
        case .focus: "brain.head.profile"
        case .reminders: "checklist"
        case .glance: "square.grid.3x1.below.line.grid.1x2"
        case .system: "gauge.with.dots.needle.67percent"
        case .shortcuts: "square.2.layers.3d.fill"
        case .toggles: "switch.2"
        case .aiUsage: "sparkles"
        case .lyrics: "quote.bubble.fill"
        }
    }

    static let defaultSet: [HomeWidget] = [.media, .calendar, .weather, .focus, .glance]
}

enum NotchStyle: String, CaseIterable, Identifiable, Codable {
    case black, glass
    var id: String { rawValue }
    var title: String { self == .black ? "Black" : "Glass" }
}

enum NotchSize: String, CaseIterable, Identifiable, Codable {
    case compact, regular, large
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var scale: CGFloat {
        switch self {
        case .compact: 0.9
        case .regular: 1.0
        case .large: 1.14
        }
    }
}

/// Opens a given panel when the notch opens while a given app is frontmost.
struct ContextRule: Identifiable, Codable, Hashable {
    var id = UUID()
    var bundleID: String
    var appName: String
    var tab: NotchTab
}

@MainActor
final class SettingsStore: ObservableObject {
    private enum Key {
        static let openOnHover = "openOnHover"
        static let hoverDelay = "hoverDelay"
        static let showVirtualNotch = "showVirtualNotch"
        static let showOnAllDisplays = "showOnAllDisplays"
        static let haptics = "hapticsEnabled"
        static let style = "notchStyle"
        static let size = "notchSize"
        static let swipeTabs = "swipeBetweenTabs"
        static let tabs = "tabs.v2"
        static let homeWidgets = "homeWidgets"
        static let contextModes = "contextModesEnabled"
        static let contextRules = "contextRules"
        static let agentServer = "agentServerEnabled"
        static let agentPort = "agentPort"
        static let agentTimeout = "agentTimeout"
        static let openOnAgent = "openOnAgentRequest"
        static let agentDoneNotices = "agentDoneNotices"
        static let focusMinutes = "focusMinutes"
        static let shortBreak = "shortBreakMinutes"
        static let longBreak = "longBreakMinutes"
        static let longBreakEvery = "longBreakEvery"
        static let autoAdvance = "pomodoroAutoAdvance"
        static let focusStart = "focusStartShortcut"
        static let focusEnd = "focusEndShortcut"
        static let clipboard = "clipboardEnabled"
        static let shelfLimit = "shelfLimit"
        static let shelfExpiry = "shelfExpiryHours"
        static let volumeHUD = "volumeHUDEnabled"
        static let brightnessHUD = "brightnessHUDEnabled"
        static let batteryActivity = "batteryActivityEnabled"
        static let mediaActivity = "mediaActivityEnabled"
        static let meetingActivity = "meetingActivityEnabled"
        static let onboarded = "hasOnboarded"
        static let mediaSource = "mediaSource"
        static let capsLockActivity = "capsLockActivity"
        static let privacyIndicators = "privacyIndicators"
        static let audioDeviceActivity = "audioDeviceActivity"
        static let inputSourceActivity = "inputSourceActivity"
        static let networkActivity = "networkActivity"
        static let screenshotActivity = "screenshotActivity"
        static let screenshotsToShelf = "screenshotsToShelf"
        static let downloadActivity = "downloadActivity"
        static let cornerRadius = "cornerRadius"
        static let tabShortcuts = "tabShortcuts"
        static let widgetDividers = "widgetDividers"
        static let agentSound = "agentSound"
        static let openOnCopy = "openOnCopy"
        static let playerShowsProgress = "playerShowsProgress"
        static let lockSound = "lockSound"
        static let showDownloadInFinder = "showDownloadInFinder"
        static let closeDelay = "closeDelay"
        static let prompterSpeed = "prompterSpeed"
        static let prompterSize = "prompterSize"
        static let prompterText = "prompterText"
        static let appNotifications = "appNotifications"
        static let mutedNotificationApps = "mutedNotificationApps"
        static let profiles = "profiles"
        static let lockScreenNotch = "lockScreenNotch"
        static let cursorUsage = "cursorUsage"
        static let lockScreenWidgets = "lockScreenWidgets"
        static let lockScreenWidgetsAtTop = "lockScreenWidgetsAtTop"
        static let lyricsEnabled = "lyricsEnabled"
        static let waveUsesArtworkColor = "waveUsesArtworkColor"
        static let liveAudioLevels = "liveAudioLevels"
        static let dictationEnabled = "dictationEnabled"
        static let windowHotkeys = "windowHotkeys"
        static let companionMode = "companionMode"
        static let airdropActivity = "airdropActivity"
        static let screenRecordingActivity = "screenRecordingActivity"
        static let quietDuringFocus = "quietDuringFocus"
        static let quietDuringCalls = "quietDuringCalls"
        static let quietInFullScreen = "quietInFullScreen"
        static let quietSummary = "quietSummary"
        static let callShowsNextEvent = "callShowsNextEvent"
        static let lowBatteryActivity = "lowBatteryActivity"
        static let mediaShowWhenPaused = "mediaShowWhenPaused"
        static let trackChangePeek = "trackChangePeek"
        static let remindersSync = "remindersSync"
        static let deviceBatteryAlerts = "deviceBatteryAlerts"
        static let callActivity = "callActivity"
        static let downloadProgressActivity = "downloadProgressActivity"
        static let bluetoothActivity = "bluetoothActivity"
        static let displayActivity = "displayActivity"
        static let unlockActivity = "unlockActivity"
        static let airDropRequests = "airDropRequests"
        static let meetingAutoStart = "meetingAutoStart"
        static let meetingAutoAnswer = "meetingAutoAnswer"
        static let breakReminders = "breakReminders"
        static let breakEveryMinutes = "breakEveryMinutes"
        static let waterGoal = "waterGoal"
        static let gitLabHost = "gitLabHost"
        static let codeAlerts = "codeAlerts"
        static let profilesSeeded = "profilesSeeded.v1"
        static let externalActivities = "externalActivities"
        static let hideMenuBarWhileOpen = "hideMenuBarWhileOpen"
        static let artworkGlow = "artworkGlow"
        static let downloadsToShelf = "downloadsToShelf"
        static let twoActivities = "twoActivities"
        static let keepOpenWhileTyping = "keepOpenWhileTyping"
        static let hideInFullScreen = "hideInFullScreen"
        static let notchWidthAdjust = "notchWidthAdjust"
        static let notchHeightAdjust = "notchHeightAdjust"
    }

    static let defaultContextRules: [ContextRule] = [
        ContextRule(bundleID: "com.figma.Desktop", appName: "Figma", tab: .shelf),
        ContextRule(bundleID: "us.zoom.xos", appName: "zoom.us", tab: .calendar),
        ContextRule(bundleID: "com.apple.Terminal", appName: "Terminal", tab: .agent),
        ContextRule(bundleID: "com.googlecode.iterm2", appName: "iTerm", tab: .agent),
        ContextRule(bundleID: "com.microsoft.VSCode", appName: "Visual Studio Code", tab: .agent),
        ContextRule(bundleID: "com.spotify.client", appName: "Spotify", tab: .media),
        ContextRule(bundleID: "com.apple.Music", appName: "Music", tab: .media)
    ]

    private let defaults = UserDefaults.standard

    @Published var openOnHover: Bool { didSet { defaults.set(openOnHover, forKey: Key.openOnHover) } }
    @Published var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: Key.hoverDelay) } }
    @Published var showVirtualNotch: Bool { didSet { defaults.set(showVirtualNotch, forKey: Key.showVirtualNotch) } }
    @Published var showOnAllDisplays: Bool { didSet { defaults.set(showOnAllDisplays, forKey: Key.showOnAllDisplays) } }
    @Published var hapticsEnabled: Bool { didSet { defaults.set(hapticsEnabled, forKey: Key.haptics) } }
    @Published var style: NotchStyle { didSet { defaults.set(style.rawValue, forKey: Key.style) } }
    @Published var size: NotchSize { didSet { defaults.set(size.rawValue, forKey: Key.size) } }
    @Published var swipeBetweenTabs: Bool { didSet { defaults.set(swipeBetweenTabs, forKey: Key.swipeTabs) } }
    @Published var tabs: [NotchTab] { didSet { defaults.set(tabs.map(\.rawValue), forKey: Key.tabs) } }
    @Published var homeWidgets: [HomeWidget] { didSet { defaults.set(homeWidgets.map(\.rawValue), forKey: Key.homeWidgets) } }
    @Published var contextModesEnabled: Bool { didSet { defaults.set(contextModesEnabled, forKey: Key.contextModes) } }
    @Published var contextRules: [ContextRule] {
        didSet { defaults.set(try? JSONEncoder().encode(contextRules), forKey: Key.contextRules) }
    }
    @Published var agentServerEnabled: Bool { didSet { defaults.set(agentServerEnabled, forKey: Key.agentServer) } }
    @Published var agentPort: Int { didSet { defaults.set(agentPort, forKey: Key.agentPort) } }
    @Published var agentTimeout: Int { didSet { defaults.set(agentTimeout, forKey: Key.agentTimeout) } }
    @Published var openOnAgentRequest: Bool { didSet { defaults.set(openOnAgentRequest, forKey: Key.openOnAgent) } }
    @Published var agentDoneNotices: Bool { didSet { defaults.set(agentDoneNotices, forKey: Key.agentDoneNotices) } }
    @Published var focusMinutes: Int { didSet { defaults.set(focusMinutes, forKey: Key.focusMinutes) } }
    @Published var shortBreakMinutes: Int { didSet { defaults.set(shortBreakMinutes, forKey: Key.shortBreak) } }
    @Published var longBreakMinutes: Int { didSet { defaults.set(longBreakMinutes, forKey: Key.longBreak) } }
    @Published var longBreakEvery: Int { didSet { defaults.set(longBreakEvery, forKey: Key.longBreakEvery) } }
    @Published var pomodoroAutoAdvance: Bool { didSet { defaults.set(pomodoroAutoAdvance, forKey: Key.autoAdvance) } }
    @Published var focusStartShortcut: String { didSet { defaults.set(focusStartShortcut, forKey: Key.focusStart) } }
    @Published var focusEndShortcut: String { didSet { defaults.set(focusEndShortcut, forKey: Key.focusEnd) } }
    @Published var clipboardEnabled: Bool { didSet { defaults.set(clipboardEnabled, forKey: Key.clipboard) } }
    @Published var shelfLimit: Int { didSet { defaults.set(shelfLimit, forKey: Key.shelfLimit) } }
    @Published var shelfExpiryHours: Int { didSet { defaults.set(shelfExpiryHours, forKey: Key.shelfExpiry) } }
    @Published var volumeHUDEnabled: Bool { didSet { defaults.set(volumeHUDEnabled, forKey: Key.volumeHUD) } }
    @Published var brightnessHUDEnabled: Bool { didSet { defaults.set(brightnessHUDEnabled, forKey: Key.brightnessHUD) } }
    @Published var batteryActivityEnabled: Bool { didSet { defaults.set(batteryActivityEnabled, forKey: Key.batteryActivity) } }
    @Published var mediaActivityEnabled: Bool { didSet { defaults.set(mediaActivityEnabled, forKey: Key.mediaActivity) } }
    @Published var meetingActivityEnabled: Bool { didSet { defaults.set(meetingActivityEnabled, forKey: Key.meetingActivity) } }
    @Published var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: Key.onboarded) } }
    @Published var mediaSource: MediaSourcePreference { didSet { defaults.set(mediaSource.rawValue, forKey: Key.mediaSource) } }
    @Published var capsLockActivity: Bool { didSet { defaults.set(capsLockActivity, forKey: Key.capsLockActivity) } }
    @Published var privacyIndicators: Bool { didSet { defaults.set(privacyIndicators, forKey: Key.privacyIndicators) } }
    @Published var audioDeviceActivity: Bool { didSet { defaults.set(audioDeviceActivity, forKey: Key.audioDeviceActivity) } }
    @Published var inputSourceActivity: Bool { didSet { defaults.set(inputSourceActivity, forKey: Key.inputSourceActivity) } }
    @Published var networkActivity: Bool { didSet { defaults.set(networkActivity, forKey: Key.networkActivity) } }
    @Published var screenshotActivity: Bool { didSet { defaults.set(screenshotActivity, forKey: Key.screenshotActivity) } }
    @Published var screenshotsToShelf: Bool { didSet { defaults.set(screenshotsToShelf, forKey: Key.screenshotsToShelf) } }
    @Published var downloadActivity: Bool { didSet { defaults.set(downloadActivity, forKey: Key.downloadActivity) } }
    @Published var cornerRadius: Double { didSet { defaults.set(cornerRadius, forKey: Key.cornerRadius) } }
    @Published var tabShortcuts: Bool { didSet { defaults.set(tabShortcuts, forKey: Key.tabShortcuts) } }
    @Published var widgetDividers: Bool { didSet { defaults.set(widgetDividers, forKey: Key.widgetDividers) } }
    @Published var agentSound: Bool { didSet { defaults.set(agentSound, forKey: Key.agentSound) } }
    @Published var openOnCopy: Bool { didSet { defaults.set(openOnCopy, forKey: Key.openOnCopy) } }
    @Published var playerShowsProgress: Bool { didSet { defaults.set(playerShowsProgress, forKey: Key.playerShowsProgress) } }
    @Published var lockSound: Bool { didSet { defaults.set(lockSound, forKey: Key.lockSound) } }
    @Published var showDownloadInFinder: Bool { didSet { defaults.set(showDownloadInFinder, forKey: Key.showDownloadInFinder) } }
    @Published var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: Key.closeDelay) } }
    @Published var prompterSpeed: Double { didSet { defaults.set(prompterSpeed, forKey: Key.prompterSpeed) } }
    @Published var prompterSize: Double { didSet { defaults.set(prompterSize, forKey: Key.prompterSize) } }
    @Published var prompterText: String { didSet { defaults.set(prompterText, forKey: Key.prompterText) } }
    @Published var appNotifications: Bool { didSet { defaults.set(appNotifications, forKey: Key.appNotifications) } }
    @Published var mutedNotificationApps: [String] { didSet { defaults.set(mutedNotificationApps, forKey: Key.mutedNotificationApps) } }
    @Published var profiles: [NotchProfile] { didSet { defaults.set(try? JSONEncoder().encode(profiles), forKey: Key.profiles) } }
    @Published var lockScreenWidgets: Bool { didSet { defaults.set(lockScreenWidgets, forKey: Key.lockScreenWidgets) } }
    @Published var lockScreenWidgetsAtTop: Bool { didSet { defaults.set(lockScreenWidgetsAtTop, forKey: Key.lockScreenWidgetsAtTop) } }
    @Published var cursorUsage: Bool { didSet { defaults.set(cursorUsage, forKey: Key.cursorUsage) } }
    @Published var lockScreenNotch: Bool { didSet { defaults.set(lockScreenNotch, forKey: Key.lockScreenNotch) } }
    @Published var activeProfile: String? { didSet { defaults.set(activeProfile, forKey: "activeProfile") } }
    @Published var lyricsEnabled: Bool { didSet { defaults.set(lyricsEnabled, forKey: Key.lyricsEnabled) } }
    @Published var waveUsesArtworkColor: Bool { didSet { defaults.set(waveUsesArtworkColor, forKey: Key.waveUsesArtworkColor) } }
    @Published var liveAudioLevels: Bool { didSet { defaults.set(liveAudioLevels, forKey: Key.liveAudioLevels) } }
    @Published var dictationEnabled: Bool { didSet { defaults.set(dictationEnabled, forKey: Key.dictationEnabled) } }
    @Published var windowHotkeys: Bool { didSet { defaults.set(windowHotkeys, forKey: Key.windowHotkeys) } }
    @Published var companionMode: Bool { didSet { defaults.set(companionMode, forKey: Key.companionMode) } }
    @Published var airdropActivity: Bool { didSet { defaults.set(airdropActivity, forKey: Key.airdropActivity) } }
    @Published var screenRecordingActivity: Bool { didSet { defaults.set(screenRecordingActivity, forKey: Key.screenRecordingActivity) } }
    @Published var quietDuringFocus: Bool { didSet { defaults.set(quietDuringFocus, forKey: Key.quietDuringFocus) } }
    @Published var quietDuringCalls: Bool { didSet { defaults.set(quietDuringCalls, forKey: Key.quietDuringCalls) } }
    @Published var quietInFullScreen: Bool { didSet { defaults.set(quietInFullScreen, forKey: Key.quietInFullScreen) } }
    @Published var quietSummary: Bool { didSet { defaults.set(quietSummary, forKey: Key.quietSummary) } }
    @Published var callShowsNextEvent: Bool { didSet { defaults.set(callShowsNextEvent, forKey: Key.callShowsNextEvent) } }
    @Published var lowBatteryActivity: Bool { didSet { defaults.set(lowBatteryActivity, forKey: Key.lowBatteryActivity) } }
    @Published var mediaShowWhenPaused: Bool { didSet { defaults.set(mediaShowWhenPaused, forKey: Key.mediaShowWhenPaused) } }
    @Published var trackChangePeek: Bool { didSet { defaults.set(trackChangePeek, forKey: Key.trackChangePeek) } }
    @Published var remindersSync: Bool { didSet { defaults.set(remindersSync, forKey: Key.remindersSync) } }
    @Published var deviceBatteryAlerts: Bool { didSet { defaults.set(deviceBatteryAlerts, forKey: Key.deviceBatteryAlerts) } }
    @Published var callActivity: Bool { didSet { defaults.set(callActivity, forKey: Key.callActivity) } }
    @Published var downloadProgressActivity: Bool { didSet { defaults.set(downloadProgressActivity, forKey: Key.downloadProgressActivity) } }
    @Published var bluetoothActivity: Bool { didSet { defaults.set(bluetoothActivity, forKey: Key.bluetoothActivity) } }
    @Published var displayActivity: Bool { didSet { defaults.set(displayActivity, forKey: Key.displayActivity) } }
    @Published var unlockActivity: Bool { didSet { defaults.set(unlockActivity, forKey: Key.unlockActivity) } }
    @Published var airDropRequests: Bool { didSet { defaults.set(airDropRequests, forKey: Key.airDropRequests) } }
    /// The meeting copilot starts by itself when a call begins.
    @Published var meetingAutoStart: Bool { didSet { defaults.set(meetingAutoStart, forKey: Key.meetingAutoStart) } }
    /// The meeting copilot answers the other side's questions as they're asked.
    @Published var meetingAutoAnswer: Bool { didSet { defaults.set(meetingAutoAnswer, forKey: Key.meetingAutoAnswer) } }
    /// A nudge in the notch after this long at the Mac without a break.
    @Published var breakReminders: Bool { didSet { defaults.set(breakReminders, forKey: Key.breakReminders) } }
    @Published var breakEveryMinutes: Int { didSet { defaults.set(breakEveryMinutes, forKey: Key.breakEveryMinutes) } }
    @Published var waterGoal: Int { didSet { defaults.set(waterGoal, forKey: Key.waterGoal) } }
    /// The GitLab server for pull requests: gitlab.com or a company's own.
    @Published var gitLabHost: String { didSet { defaults.set(gitLabHost, forKey: Key.gitLabHost) } }
    /// An alert in the notch when a pipeline on one of your pull requests passes or fails.
    @Published var codeAlerts: Bool { didSet { defaults.set(codeAlerts, forKey: Key.codeAlerts) } }
    @Published var externalActivities: Bool { didSet { defaults.set(externalActivities, forKey: Key.externalActivities) } }
    @Published var hideMenuBarWhileOpen: Bool { didSet { defaults.set(hideMenuBarWhileOpen, forKey: Key.hideMenuBarWhileOpen) } }
    @Published var artworkGlow: Bool { didSet { defaults.set(artworkGlow, forKey: Key.artworkGlow) } }
    @Published var downloadsToShelf: Bool { didSet { defaults.set(downloadsToShelf, forKey: Key.downloadsToShelf) } }
    @Published var twoActivities: Bool { didSet { defaults.set(twoActivities, forKey: Key.twoActivities) } }
    @Published var keepOpenWhileTyping: Bool { didSet { defaults.set(keepOpenWhileTyping, forKey: Key.keepOpenWhileTyping) } }
    @Published var hideInFullScreen: Bool { didSet { defaults.set(hideInFullScreen, forKey: Key.hideInFullScreen) } }
    @Published var notchWidthAdjust: Double { didSet { defaults.set(notchWidthAdjust, forKey: Key.notchWidthAdjust) } }
    @Published var notchHeightAdjust: Double { didSet { defaults.set(notchHeightAdjust, forKey: Key.notchHeightAdjust) } }

    init() {
        let d = UserDefaults.standard
        Self.migrateFromMacIsland(into: d)
        d.register(defaults: [
            Key.openOnHover: true,
            Key.hoverDelay: 0.1,
            Key.showVirtualNotch: true,
            Key.showOnAllDisplays: false,
            Key.haptics: true,
            Key.style: NotchStyle.black.rawValue,
            Key.size: NotchSize.regular.rawValue,
            Key.swipeTabs: true,
            Key.contextModes: true,
            Key.agentServer: true,
            Key.agentPort: 47821,
            Key.agentTimeout: 150,
            Key.openOnAgent: true,
            Key.agentDoneNotices: true,
            Key.focusMinutes: 25,
            Key.shortBreak: 5,
            Key.longBreak: 15,
            Key.longBreakEvery: 4,
            Key.autoAdvance: false,
            Key.focusStart: "",
            Key.focusEnd: "",
            Key.clipboard: true,
            Key.shelfLimit: 30,
            Key.shelfExpiry: 0,
            Key.volumeHUD: true,
            Key.brightnessHUD: true,
            Key.batteryActivity: true,
            Key.mediaActivity: true,
            Key.meetingActivity: true,
            Key.onboarded: false,
            Key.mediaSource: MediaSourcePreference.automatic.rawValue,
            Key.capsLockActivity: true,
            Key.privacyIndicators: true,
            Key.audioDeviceActivity: true,
            Key.inputSourceActivity: true,
            Key.networkActivity: true,
            Key.screenshotActivity: true,
            Key.screenshotsToShelf: true,
            Key.downloadActivity: true,
            Key.cornerRadius: Radius.card,
            Key.tabShortcuts: true,
            Key.widgetDividers: true,
            Key.agentSound: false,
            Key.openOnCopy: false,
            Key.playerShowsProgress: true,
            Key.lockSound: false,
            Key.showDownloadInFinder: true,
            Key.closeDelay: 0.3,
            Key.prompterSpeed: 1.0,
            Key.prompterSize: 20,
            Key.appNotifications: true,
            Key.cursorUsage: true,
            Key.lockScreenWidgets: true,
            Key.lockScreenNotch: true,
            Key.lockScreenWidgetsAtTop: false,
            Key.lyricsEnabled: true,
            Key.waveUsesArtworkColor: true,
            Key.liveAudioLevels: true,
            Key.dictationEnabled: true,
            Key.windowHotkeys: true,
            Key.companionMode: false,
            Key.airdropActivity: true,
            Key.screenRecordingActivity: true,
            Key.quietDuringFocus: true,
            Key.quietDuringCalls: true,
            Key.quietInFullScreen: true,
            Key.quietSummary: true,
            Key.callShowsNextEvent: true,
            Key.lowBatteryActivity: true,
            Key.mediaShowWhenPaused: true,
            Key.trackChangePeek: true,
            Key.remindersSync: true,
            Key.deviceBatteryAlerts: true,
            Key.callActivity: true,
            Key.downloadProgressActivity: true,
            Key.bluetoothActivity: true,
            Key.displayActivity: true,
            Key.unlockActivity: true,
            Key.airDropRequests: true,
            Key.meetingAutoStart: false,
            Key.meetingAutoAnswer: true,
            Key.breakReminders: true,
            Key.breakEveryMinutes: 50,
            Key.waterGoal: 8,
            Key.gitLabHost: "gitlab.com",
            Key.codeAlerts: true,
            Key.externalActivities: true,
            Key.hideMenuBarWhileOpen: true,
            Key.artworkGlow: true,
            Key.downloadsToShelf: false,
            Key.twoActivities: true,
            Key.keepOpenWhileTyping: true,
            Key.hideInFullScreen: false,
            Key.notchWidthAdjust: 0.0,
            Key.notchHeightAdjust: 0.0
        ])

        openOnHover = d.bool(forKey: Key.openOnHover)
        hoverDelay = d.double(forKey: Key.hoverDelay)
        showVirtualNotch = d.bool(forKey: Key.showVirtualNotch)
        showOnAllDisplays = d.bool(forKey: Key.showOnAllDisplays)
        hapticsEnabled = d.bool(forKey: Key.haptics)
        style = NotchStyle(rawValue: d.string(forKey: Key.style) ?? "") ?? .black
        size = NotchSize(rawValue: d.string(forKey: Key.size) ?? "") ?? .regular
        swipeBetweenTabs = d.bool(forKey: Key.swipeTabs)

        let storedTabs = (d.stringArray(forKey: Key.tabs) ?? []).compactMap(NotchTab.init(rawValue:))
        var chosenTabs = storedTabs.isEmpty ? NotchTab.defaultOrder : storedTabs
        if !d.bool(forKey: "addedTabs.v3") {
            for tab in NotchTab.addedLater where !chosenTabs.contains(tab) {
                let index = min(chosenTabs.firstIndex(of: .shelf).map { $0 + 1 } ?? chosenTabs.count, chosenTabs.count)
                chosenTabs.insert(tab, at: index)
            }
            d.set(true, forKey: "addedTabs.v3")
            d.set(chosenTabs.map(\.rawValue), forKey: Key.tabs)
        }
        if !d.bool(forKey: "addedTabs.v4") {
            if !chosenTabs.contains(.commands) {
                chosenTabs.insert(.commands, at: min(chosenTabs.firstIndex(of: .shelf).map { $0 + 1 } ?? chosenTabs.count, chosenTabs.count))
            }
            d.set(true, forKey: "addedTabs.v4")
            d.set(chosenTabs.map(\.rawValue), forKey: Key.tabs)
        }
        if !d.bool(forKey: "addedTabs.v5") {
            if !chosenTabs.contains(.meeting) {
                chosenTabs.insert(.meeting, at: min(chosenTabs.firstIndex(of: .calendar).map { $0 + 1 } ?? chosenTabs.count, chosenTabs.count))
            }
            d.set(true, forKey: "addedTabs.v5")
            d.set(chosenTabs.map(\.rawValue), forKey: Key.tabs)
        }
        if !d.bool(forKey: "addedTabs.v6") {
            let anchor = chosenTabs.firstIndex(of: .meeting).map { $0 + 1 } ?? chosenTabs.count
            for (offset, tab) in [NotchTab.coding, .code].enumerated() where !chosenTabs.contains(tab) {
                chosenTabs.insert(tab, at: min(anchor + offset, chosenTabs.count))
            }
            let after = chosenTabs.firstIndex(of: .system).map { $0 + 1 } ?? chosenTabs.count
            for (offset, tab) in [NotchTab.health, .activities].enumerated() where !chosenTabs.contains(tab) {
                chosenTabs.insert(tab, at: min(after + offset, chosenTabs.count))
            }
            d.set(true, forKey: "addedTabs.v6")
            d.set(chosenTabs.map(\.rawValue), forKey: Key.tabs)
        }
        if !d.bool(forKey: "tabs.merged.v7") {
            chosenTabs = Self.mergeTabs(chosenTabs)
            d.set(true, forKey: "tabs.merged.v7")
            d.set(chosenTabs.map(\.rawValue), forKey: Key.tabs)
            if let data = d.data(forKey: Key.profiles),
               var stored = try? JSONDecoder().decode([NotchProfile].self, from: data) {
                for index in stored.indices { stored[index].tabs = Self.mergeTabs(stored[index].tabs) }
                d.set(try? JSONEncoder().encode(stored), forKey: Key.profiles)
            }
        }
        tabs = chosenTabs
        let storedWidgets = (d.stringArray(forKey: Key.homeWidgets) ?? []).compactMap(HomeWidget.init(rawValue:))
        homeWidgets = d.object(forKey: Key.homeWidgets) == nil ? HomeWidget.defaultSet : storedWidgets

        contextModesEnabled = d.bool(forKey: Key.contextModes)
        if let data = d.data(forKey: Key.contextRules),
           let rules = try? JSONDecoder().decode([ContextRule].self, from: data) {
            contextRules = rules
        } else {
            contextRules = Self.defaultContextRules
        }

        agentServerEnabled = d.bool(forKey: Key.agentServer)
        agentPort = d.integer(forKey: Key.agentPort)
        agentTimeout = d.integer(forKey: Key.agentTimeout)
        openOnAgentRequest = d.bool(forKey: Key.openOnAgent)
        agentDoneNotices = d.bool(forKey: Key.agentDoneNotices)
        focusMinutes = d.integer(forKey: Key.focusMinutes)
        shortBreakMinutes = d.integer(forKey: Key.shortBreak)
        longBreakMinutes = d.integer(forKey: Key.longBreak)
        longBreakEvery = d.integer(forKey: Key.longBreakEvery)
        pomodoroAutoAdvance = d.bool(forKey: Key.autoAdvance)
        focusStartShortcut = d.string(forKey: Key.focusStart) ?? ""
        focusEndShortcut = d.string(forKey: Key.focusEnd) ?? ""
        clipboardEnabled = d.bool(forKey: Key.clipboard)
        shelfLimit = d.integer(forKey: Key.shelfLimit)
        shelfExpiryHours = d.integer(forKey: Key.shelfExpiry)
        volumeHUDEnabled = d.bool(forKey: Key.volumeHUD)
        brightnessHUDEnabled = d.bool(forKey: Key.brightnessHUD)
        batteryActivityEnabled = d.bool(forKey: Key.batteryActivity)
        mediaActivityEnabled = d.bool(forKey: Key.mediaActivity)
        meetingActivityEnabled = d.bool(forKey: Key.meetingActivity)
        hasOnboarded = d.bool(forKey: Key.onboarded)
        mediaSource = MediaSourcePreference(rawValue: d.string(forKey: Key.mediaSource) ?? "") ?? .automatic
        capsLockActivity = d.bool(forKey: Key.capsLockActivity)
        privacyIndicators = d.bool(forKey: Key.privacyIndicators)
        audioDeviceActivity = d.bool(forKey: Key.audioDeviceActivity)
        inputSourceActivity = d.bool(forKey: Key.inputSourceActivity)
        networkActivity = d.bool(forKey: Key.networkActivity)
        screenshotActivity = d.bool(forKey: Key.screenshotActivity)
        screenshotsToShelf = d.bool(forKey: Key.screenshotsToShelf)
        downloadActivity = d.bool(forKey: Key.downloadActivity)
        // Rounder corners by default from v4: an untouched 16 pt (the old default) moves up to 22 pt.
        // v6 matches NotchNook's measured shape: 12 pt flare at the top of the open notch, and paused music stays.
        // v8: Lock Screen widgets on by default, now that they're part of the product.
        if !d.bool(forKey: "lockScreen.v8") {
            d.set(true, forKey: Key.lockScreenWidgets)
            d.set(true, forKey: "lockScreen.v8")
        }
        if !d.bool(forKey: "notchShape.v7") {
            d.set(20.0, forKey: Key.cornerRadius)
            d.set(true, forKey: "notchShape.v7")
        }
        if !d.bool(forKey: "notchShape.v6") {
            d.set(20.0, forKey: Key.cornerRadius)
            d.set(true, forKey: Key.mediaShowWhenPaused)
            d.set(true, forKey: "notchShape.v6")
            d.set(true, forKey: "cornerRadius.v5")
            d.set(true, forKey: "cornerRadius.v4")
        }
        if !d.bool(forKey: "cornerRadius.v5") {
            if d.double(forKey: Key.cornerRadius) <= 22 { d.set(28.0, forKey: Key.cornerRadius) }
            d.set(true, forKey: "cornerRadius.v5")
            d.set(true, forKey: "cornerRadius.v4")
        }
        if !d.bool(forKey: "cornerRadius.v4") {
            if d.double(forKey: Key.cornerRadius) <= 16 { d.set(22.0, forKey: Key.cornerRadius) }
            d.set(true, forKey: "cornerRadius.v4")
        }
        cornerRadius = d.double(forKey: Key.cornerRadius)
        tabShortcuts = d.bool(forKey: Key.tabShortcuts)
        widgetDividers = d.bool(forKey: Key.widgetDividers)
        agentSound = d.bool(forKey: Key.agentSound)
        openOnCopy = d.bool(forKey: Key.openOnCopy)
        playerShowsProgress = d.bool(forKey: Key.playerShowsProgress)
        lockSound = d.bool(forKey: Key.lockSound)
        showDownloadInFinder = d.bool(forKey: Key.showDownloadInFinder)
        closeDelay = d.double(forKey: Key.closeDelay)
        prompterSpeed = d.double(forKey: Key.prompterSpeed)
        prompterSize = d.double(forKey: Key.prompterSize)
        prompterText = d.string(forKey: Key.prompterText) ?? ""
        appNotifications = d.bool(forKey: Key.appNotifications)
        mutedNotificationApps = d.stringArray(forKey: Key.mutedNotificationApps) ?? []
        var loadedProfiles = d.data(forKey: Key.profiles).flatMap { try? JSONDecoder().decode([NotchProfile].self, from: $0) } ?? []
        activeProfile = d.string(forKey: "activeProfile")
        if !d.bool(forKey: Key.profilesSeeded) {
            d.set(true, forKey: Key.profilesSeeded)
            if loadedProfiles.isEmpty {
                let storedWidgets = (d.stringArray(forKey: Key.homeWidgets) ?? []).compactMap(HomeWidget.init(rawValue:))
                loadedProfiles = Self.presetProfiles(current: chosenTabs, widgets: d.object(forKey: Key.homeWidgets) == nil ? HomeWidget.defaultSet : storedWidgets)
                d.set(try? JSONEncoder().encode(loadedProfiles), forKey: Key.profiles)
                if d.string(forKey: "activeProfile") == nil {
                    activeProfile = "Everything"
                    d.set("Everything", forKey: "activeProfile")
                }
            }
        }
        profiles = loadedProfiles
        lockScreenNotch = d.bool(forKey: Key.lockScreenNotch)
        cursorUsage = d.bool(forKey: Key.cursorUsage)
        lockScreenWidgets = d.bool(forKey: Key.lockScreenWidgets)
        lockScreenWidgetsAtTop = d.bool(forKey: Key.lockScreenWidgetsAtTop)
        lyricsEnabled = d.bool(forKey: Key.lyricsEnabled)
        waveUsesArtworkColor = d.bool(forKey: Key.waveUsesArtworkColor)
        liveAudioLevels = d.bool(forKey: Key.liveAudioLevels)
        dictationEnabled = d.bool(forKey: Key.dictationEnabled)
        windowHotkeys = d.bool(forKey: Key.windowHotkeys)
        companionMode = d.bool(forKey: Key.companionMode)
        airdropActivity = d.bool(forKey: Key.airdropActivity)
        screenRecordingActivity = d.bool(forKey: Key.screenRecordingActivity)
        quietDuringFocus = d.bool(forKey: Key.quietDuringFocus)
        quietDuringCalls = d.bool(forKey: Key.quietDuringCalls)
        quietInFullScreen = d.bool(forKey: Key.quietInFullScreen)
        quietSummary = d.bool(forKey: Key.quietSummary)
        callShowsNextEvent = d.bool(forKey: Key.callShowsNextEvent)
        lowBatteryActivity = d.bool(forKey: Key.lowBatteryActivity)
        mediaShowWhenPaused = d.bool(forKey: Key.mediaShowWhenPaused)
        trackChangePeek = d.bool(forKey: Key.trackChangePeek)
        remindersSync = d.bool(forKey: Key.remindersSync)
        deviceBatteryAlerts = d.bool(forKey: Key.deviceBatteryAlerts)
        callActivity = d.bool(forKey: Key.callActivity)
        downloadProgressActivity = d.bool(forKey: Key.downloadProgressActivity)
        bluetoothActivity = d.bool(forKey: Key.bluetoothActivity)
        displayActivity = d.bool(forKey: Key.displayActivity)
        unlockActivity = d.bool(forKey: Key.unlockActivity)
        airDropRequests = d.bool(forKey: Key.airDropRequests)
        meetingAutoStart = d.bool(forKey: Key.meetingAutoStart)
        meetingAutoAnswer = d.bool(forKey: Key.meetingAutoAnswer)
        breakReminders = d.bool(forKey: Key.breakReminders)
        breakEveryMinutes = max(10, d.integer(forKey: Key.breakEveryMinutes))
        waterGoal = max(1, d.integer(forKey: Key.waterGoal))
        gitLabHost = d.string(forKey: Key.gitLabHost) ?? "gitlab.com"
        codeAlerts = d.bool(forKey: Key.codeAlerts)
        externalActivities = d.bool(forKey: Key.externalActivities)
        hideMenuBarWhileOpen = d.bool(forKey: Key.hideMenuBarWhileOpen)
        artworkGlow = d.bool(forKey: Key.artworkGlow)
        downloadsToShelf = d.bool(forKey: Key.downloadsToShelf)
        twoActivities = d.bool(forKey: Key.twoActivities)
        keepOpenWhileTyping = d.bool(forKey: Key.keepOpenWhileTyping)
        hideInFullScreen = d.bool(forKey: Key.hideInFullScreen)
        notchWidthAdjust = d.double(forKey: Key.notchWidthAdjust)
        notchHeightAdjust = d.double(forKey: Key.notchHeightAdjust)
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        defer { objectWillChange.send() }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// Carries settings over from the app's earlier name (Notchcraft), once, so the rename keeps
    /// every switch, widget, profile and position exactly as it was.
    private static func migrateFromMacIsland(into defaults: UserDefaults) {
        guard !defaults.bool(forKey: "migratedFromNotchcraft") else { return }
        defaults.set(true, forKey: "migratedFromNotchcraft")
        let oldID = "app.notchcraft.Notchcraft"
        guard let old = UserDefaults(suiteName: oldID)?.persistentDomain(forName: oldID)
                ?? UserDefaults.standard.persistentDomain(forName: oldID) else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}


/// A saved set of panels, widgets and quiet-time rules, like MacNotch's profiles: Work, Personal, Focus.
struct NotchProfile: Codable, Identifiable, Equatable {
    var id: String { name }
    var name: String
    var tabs: [NotchTab]
    var homeWidgets: [HomeWidget]
    var appNotifications: Bool
    var quietDuringFocus: Bool
    var quietDuringCalls: Bool
    var quietInFullScreen: Bool
    var mediaActivityEnabled: Bool
}

extension SettingsStore {
    /// Saves what's set now under a name, replacing a profile with the same name.
    func saveProfile(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let profile = NotchProfile(name: trimmed, tabs: tabs, homeWidgets: homeWidgets, appNotifications: appNotifications,
                                   quietDuringFocus: quietDuringFocus, quietDuringCalls: quietDuringCalls,
                                   quietInFullScreen: quietInFullScreen, mediaActivityEnabled: mediaActivityEnabled)
        profiles.removeAll { $0.name == trimmed }
        profiles.append(profile)
        activeProfile = trimmed
    }

    func apply(_ profile: NotchProfile) {
        tabs = profile.tabs
        homeWidgets = profile.homeWidgets
        appNotifications = profile.appNotifications
        quietDuringFocus = profile.quietDuringFocus
        quietDuringCalls = profile.quietDuringCalls
        quietInFullScreen = profile.quietInFullScreen
        mediaActivityEnabled = profile.mediaActivityEnabled
        activeProfile = profile.name
    }

    /// Folds panels that became sections into their parent, keeps the order, and drops Translate and
    /// Prompter from the row (they stay in Settings › Panels for anyone who wants them back).
    static func mergeTabs(_ tabs: [NotchTab]) -> [NotchTab] {
        var result: [NotchTab] = []
        for tab in tabs {
            if [.translate, .prompter].contains(tab) { continue }
            let target = tab.mergedInto?.tab ?? tab
            if !result.contains(target) { result.append(target) }
        }
        for tab in [NotchTab.coding, .timers, .mirror] where !result.contains(tab) {
            let anchor: NotchTab = tab == .coding ? .meeting : (tab == .timers ? .coding : .launch)
            result.insert(tab, at: result.firstIndex(of: anchor).map { $0 + 1 } ?? result.count)
        }
        return result
    }

    /// Ready-made profiles like MacNotch's: everything, work, personal, focus and a simple set.
    static func presetProfiles(current: [NotchTab], widgets: [HomeWidget]) -> [NotchProfile] {
        func make(_ name: String, _ tabs: [NotchTab], _ widgets: [HomeWidget], notifications: Bool = true, quiet: Bool = true) -> NotchProfile {
            NotchProfile(name: name, tabs: tabs, homeWidgets: widgets, appNotifications: notifications,
                         quietDuringFocus: quiet, quietDuringCalls: true, quietInFullScreen: true, mediaActivityEnabled: true)
        }
        return [
            make("Everything", mergeTabs(current), widgets),
            make("Work", [.home, .calendar, .meeting, .coding, .timers, .notes, .shelf, .launch], [.calendar, .reminders, .aiUsage, .focus]),
            make("Personal", [.home, .media, .calendar, .shelf, .timers, .launch, .mirror], [.media, .weather, .calendar, .lyrics]),
            make("Focus", [.timers, .notes, .media], [.focus, .media], notifications: false),
            make("Simple", [.home, .media, .calendar, .shelf], [.media, .calendar, .weather]),
        ]
    }

    func deleteProfile(_ profile: NotchProfile) {
        profiles.removeAll { $0.name == profile.name }
        if activeProfile == profile.name { activeProfile = nil }
    }
}
