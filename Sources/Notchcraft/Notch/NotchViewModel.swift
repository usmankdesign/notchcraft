import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A live activity in the closed notch, as on the Dynamic Island.
/// Alerts (HUD, notice, banner, drop) take the whole notch for a moment.
/// Ongoing activities share it: the first sits beside the camera, a second shows as a detached bubble.
enum LiveActivity: Equatable {
    case none
    case hud(SystemMonitor.HUD)
    case notice(NoticeCenter.Notice)
    case banner(NoticeCenter.Notice)
    case drop
    case agent(Int)
    case focus
    case timer
    case meeting(Int)
    case media
    /// A live activity from another app: a call, a download, or anything posted through the API.
    case app(AppActivity)
    /// Battery at 20% or below and not charging: the level beside the camera, like iPhone's low-battery state.
    case lowBattery(Int)

    var isAlert: Bool {
        switch self {
        case .hud, .notice, .banner, .drop: true
        default: false
        }
    }

    /// How far the activity reaches out on each side of the camera.
    var wing: CGFloat {
        switch self {
        case .none: 0
        case .hud: 62
        case .notice: 132
        case .banner: 150
        case .drop: 72
        case .timer, .focus: 48
        case .app(let activity): activity.startedAt != nil || activity.endsAt != nil ? 54 : 46
        case .lowBattery: 44
        default: 42
        }
    }
}

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var isOpen = false
    @Published var isPinned = false
    @Published var tab: NotchTab = .home
    @Published var isDropTargeted = false
    @Published var isFileDragging = false
    /// The pointer is on the closed notch: it swells slightly, like a button under a finger.
    @Published var isHovering = false

    let geometry: NotchGeometry
    let services: Services

    /// Set when the notch was pinned open by an agent request, so it can unpin itself once answered.
    var pinnedByAgent = false

    var openHandler: ((NotchTab?) -> Void)?
    var closeHandler: (() -> Void)?

    static let bubbleGap: CGFloat = 7
    static let bannerExtraHeight: CGFloat = 52

    init(geometry: NotchGeometry, services: Services) {
        self.geometry = geometry
        self.services = services
        tab = services.settings.tabs.first ?? .home
    }

    /// The notch's resting size, after the fine-tune sliders in Settings.
    var baseSize: CGSize {
        let settings = services.settings
        return CGSize(
            width: max(80, geometry.closedSize.width + settings.notchWidthAdjust),
            height: max(16, geometry.closedSize.height + settings.notchHeightAdjust)
        )
    }

    // MARK: Activities

    private var alert: LiveActivity? {
        if let hud = services.system.hud { return .hud(hud) }
        if let notice = services.notices.current {
            return notice.style == .banner ? .banner(notice) : .notice(notice)
        }
        if isDropTargeted || isFileDragging { return .drop }
        return nil
    }

    /// Ongoing activities, most important first.
    private var ongoing: [LiveActivity] {
        var list: [LiveActivity] = []
        let waiting = services.agents.queue.count
        if waiting > 0 { list.append(.agent(waiting)) }
        // Calls come first, as on iPhone, then the other apps' activities by priority.
        let apps = services.activities.activities.sorted { $0.priority > $1.priority }
        for activity in apps where activity.priority >= 80 { list.append(.app(activity)) }
        if services.focus.isRunning { list.append(.focus) }
        if services.timers.nextToFinish != nil { list.append(.timer) }
        if services.settings.meetingActivityEnabled, let minutes = services.calendar.minutesUntilNextEvent, minutes <= 5 {
            list.append(.meeting(minutes))
        }
        let media = services.media
        if services.settings.mediaActivityEnabled
            && (media.isSettledPlaying || (services.settings.mediaShowWhenPaused && media.isRealMedia)) {
            list.append(.media)
        }
        for activity in apps where activity.priority < 80 { list.append(.app(activity)) }
        if services.settings.lowBatteryActivity, let battery = services.system.battery, !battery.isCharging, battery.level <= 20 {
            list.append(.lowBattery(battery.level))
        }
        return list
    }

    var liveActivity: LiveActivity {
        alert ?? ongoing.first ?? .none
    }

    /// The detached bubble: a second ongoing activity, shown only when no alert is on screen.
    var secondaryActivity: LiveActivity? {
        guard services.settings.twoActivities, alert == nil else { return nil }
        let list = ongoing
        return list.count > 1 ? list[1] : nil
    }

    var showsPrivacyDots: Bool {
        services.events.cameraInUse || services.events.microphoneInUse
    }

    /// Displays without a notch only draw one if the setting asks for it, or there is something to show.
    var showsClosedBody: Bool {
        geometry.hasHardwareNotch || services.settings.showVirtualNotch || liveActivity != .none || showsPrivacyDots
    }

    var closedSize: CGSize {
        let base = baseSize
        let swell: CGFloat = isHovering ? 1 : 0
        let activity = liveActivity
        var wing = activity.wing
        if wing == 0 && showsPrivacyDots { wing = 20 }
        var height = base.height + swell * 3
        if case .banner = activity { height = base.height + Self.bannerExtraHeight }
        return CGSize(
            width: base.width + NotchGeometry.closedTopRadius * 2 + wing * 2 + swell * 14,
            height: height
        )
    }

    var bubbleDiameter: CGFloat { baseSize.height }

    var openSize: CGSize {
        geometry.openSize(scale: services.settings.size.scale)
    }

    var currentSize: CGSize {
        isOpen ? openSize : closedSize
    }

    var animation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(duration: 0.5, bounce: 0.26)
    }

    var visibleTabs: [NotchTab] { services.settings.tabs }

    // MARK: Actions

    func open(tab: NotchTab? = nil) {
        openHandler?(tab)
    }

    func close() {
        closeHandler?()
    }

    func togglePin() {
        isPinned.toggle()
        pinnedByAgent = false
    }

    func selectTab(offset: Int) {
        let tabs = visibleTabs
        guard !tabs.isEmpty, let index = tabs.firstIndex(of: tab) else { return }
        let next = (index + offset + tabs.count) % tabs.count
        withAnimation(.spring(duration: 0.35, bounce: 0.15)) { tab = tabs[next] }
    }

    /// A click on the closed notch: like a tap on the Dynamic Island, it goes to what the activity is about.
    func activate(_ activity: LiveActivity) {
        switch activity {
        case .banner(let notice), .notice(let notice):
            if let url = notice.fileURL {
                QuickLook.shared.show([url])
            } else if let app = notice.appURL {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                services.notices.dismiss()
            } else {
                open()
            }
        case .media: open(tab: .media)
        case .agent: open(tab: .agent)
        case .focus, .timer: open(tab: .timers)
        case .meeting: open(tab: .calendar)
        case .app(let activity):
            if let url = activity.url {
                NSWorkspace.shared.open(url)
            } else if let bundle = activity.bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            } else {
                open()
            }
        default: open()
        }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let hasFiles = providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard hasFiles else { return false }
        services.shelf.add(providers: providers) { [weak self] in
            self?.open(tab: .shelf)
        }
        return true
    }
}
