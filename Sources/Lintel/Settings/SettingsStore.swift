import Combine
import Foundation
import ServiceManagement

enum NotchTab: String, CaseIterable, Identifiable, Codable, Hashable {
    case media, calendar, shelf, agent, focus, clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: "Playing"
        case .calendar: "Up next"
        case .shelf: "Shelf"
        case .agent: "Agent"
        case .focus: "Focus"
        case .clipboard: "Clipboard"
        }
    }

    var symbol: String {
        switch self {
        case .media: "music.note"
        case .calendar: "calendar"
        case .shelf: "tray.full"
        case .agent: "terminal"
        case .focus: "timer"
        case .clipboard: "doc.on.clipboard"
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
        static let tabs = "tabs"
        static let contextModes = "contextModesEnabled"
        static let contextRules = "contextRules"
        static let agentServer = "agentServerEnabled"
        static let agentPort = "agentPort"
        static let agentTimeout = "agentTimeout"
        static let openOnAgent = "openOnAgentRequest"
        static let focusMinutes = "focusMinutes"
        static let focusStart = "focusStartShortcut"
        static let focusEnd = "focusEndShortcut"
        static let clipboard = "clipboardEnabled"
        static let shelfLimit = "shelfLimit"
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
    @Published var tabs: [NotchTab] { didSet { defaults.set(tabs.map(\.rawValue), forKey: Key.tabs) } }
    @Published var contextModesEnabled: Bool { didSet { defaults.set(contextModesEnabled, forKey: Key.contextModes) } }
    @Published var contextRules: [ContextRule] {
        didSet { defaults.set(try? JSONEncoder().encode(contextRules), forKey: Key.contextRules) }
    }
    @Published var agentServerEnabled: Bool { didSet { defaults.set(agentServerEnabled, forKey: Key.agentServer) } }
    @Published var agentPort: Int { didSet { defaults.set(agentPort, forKey: Key.agentPort) } }
    @Published var agentTimeout: Int { didSet { defaults.set(agentTimeout, forKey: Key.agentTimeout) } }
    @Published var openOnAgentRequest: Bool { didSet { defaults.set(openOnAgentRequest, forKey: Key.openOnAgent) } }
    @Published var focusMinutes: Int { didSet { defaults.set(focusMinutes, forKey: Key.focusMinutes) } }
    @Published var focusStartShortcut: String { didSet { defaults.set(focusStartShortcut, forKey: Key.focusStart) } }
    @Published var focusEndShortcut: String { didSet { defaults.set(focusEndShortcut, forKey: Key.focusEnd) } }
    @Published var clipboardEnabled: Bool { didSet { defaults.set(clipboardEnabled, forKey: Key.clipboard) } }
    @Published var shelfLimit: Int { didSet { defaults.set(shelfLimit, forKey: Key.shelfLimit) } }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            Key.openOnHover: true,
            Key.hoverDelay: 0.12,
            Key.showVirtualNotch: true,
            Key.showOnAllDisplays: false,
            Key.haptics: true,
            Key.contextModes: true,
            Key.agentServer: true,
            Key.agentPort: 47821,
            Key.agentTimeout: 150,
            Key.openOnAgent: true,
            Key.focusMinutes: 25,
            Key.focusStart: "",
            Key.focusEnd: "",
            Key.clipboard: true,
            Key.shelfLimit: 20
        ])

        openOnHover = d.bool(forKey: Key.openOnHover)
        hoverDelay = d.double(forKey: Key.hoverDelay)
        showVirtualNotch = d.bool(forKey: Key.showVirtualNotch)
        showOnAllDisplays = d.bool(forKey: Key.showOnAllDisplays)
        hapticsEnabled = d.bool(forKey: Key.haptics)

        let storedTabs = (d.stringArray(forKey: Key.tabs) ?? []).compactMap(NotchTab.init(rawValue:))
        tabs = storedTabs.isEmpty ? NotchTab.allCases : storedTabs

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
        focusMinutes = d.integer(forKey: Key.focusMinutes)
        focusStartShortcut = d.string(forKey: Key.focusStart) ?? ""
        focusEndShortcut = d.string(forKey: Key.focusEnd) ?? ""
        clipboardEnabled = d.bool(forKey: Key.clipboard)
        shelfLimit = d.integer(forKey: Key.shelfLimit)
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
}
