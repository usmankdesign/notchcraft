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
    let clipboard: ClipboardHistory

    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = SettingsStore()
        self.settings = settings
        media = MediaController()
        calendar = CalendarService()
        shelf = ShelfStore(settings: settings)
        agents = AgentServer(settings: settings)
        focus = FocusTimer(settings: settings)
        clipboard = ClipboardHistory()
    }

    func start() {
        media.start()
        calendar.start()
        shelf.load()
        clipboard.setEnabled(settings.clipboardEnabled)
        if settings.agentServerEnabled {
            agents.start(port: settings.agentPort)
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
