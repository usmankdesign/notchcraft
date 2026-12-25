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
    /// Someone nearby is sending something by AirDrop: who, what, and Decline or Accept.
    case airdrop(AirDropRequests.Request)
    /// A device connecting: it turns on the left, its battery ring fills on the right.
    case device(DeviceConnections.Connection)
    /// Charging, or the battery running low with the offer of Low Power Mode, like the iPhone.
    case power(PowerAlerts.Alert)
    /// The meeting copilot is listening: a red dot and the time since it started.
    case copilot(Date)
    /// The copilot's answer to a question just asked, under the camera while it's fresh.
    case copilotAnswer(MeetingCopilot.Card)
    /// Another app's notification: its icon on the left, something about it on the right
    /// (who it's from, a count, the kind of thing), and one line of it under the camera.
    case appNotice(NoticeCenter.Notice)

    var isAlert: Bool {
        switch self {
        case .hud, .notice, .banner, .drop, .airdrop, .device, .power, .copilotAnswer, .appNotice: true
        default: false
        }
    }

    /// How far the activity reaches out on each side of the camera.
    var wing: CGFloat {
        switch self {
        case .none: 0
        case .hud: 92
        case .notice: 132
        case .banner: 150
        case .airdrop: 0
        case .device: 0
        case .power: 0
        case .copilot: 0
        case .copilotAnswer: 0
        case .appNotice: 0
        case .drop: 72
        case .timer, .focus: 48
        case .app(let activity): activity.startedAt != nil || activity.endsAt != nil ? 54 : 46
        case .lowBattery: 44
        default: 42
        }
    }
}

extension LiveActivity {
    /// A stable name for an ongoing activity, so one can be picked to stay in the notch.
    var focusKey: String? {
        switch self {
        case .agent: "agent"
        case .copilot: "copilot"
        case .focus: "focus"
        case .timer: "timer"
        case .meeting: "meeting"
        case .media: "media"
        case .lowBattery: "battery"
        case .app(let activity): "app:\(activity.id)"
        default: nil
        }
    }

    /// What the activity is called in the right-click menu's "Keep in the Notch".
    var menuTitle: String {
        switch self {
        case .agent: "Agent requests"
        case .copilot: "Meeting notes"
        case .focus: "Pomodoro"
        case .timer: "Timer"
        case .meeting: "Next event"
        case .media: "Now Playing"
        case .lowBattery: "Battery"
        case .app(let activity): activity.title
        default: "Activity"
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
    /// The pointer is over the music wave in the closed notch, which then shows play/pause.
    @Published var isHoveringMediaControl = false
    /// Home is showing the drag-to-arrange widget editor.
    @Published var isEditingWidgets = false

    let geometry: NotchGeometry
    let services: Services

    /// Set when the notch was pinned open by an agent request, so it can unpin itself once answered.
    var pinnedByAgent = false

    var openHandler: ((NotchTab?) -> Void)?
    var closeHandler: (() -> Void)?

    static let bubbleGap: CGFloat = 7
    static let bannerExtraHeight: CGFloat = 52
    static let airDropExtraHeight: CGFloat = 104
    static let copilotExtraHeight: CGFloat = 96
    static let copilotWidth: CGFloat = 520
    static let airDropWidth: CGFloat = 430
    static let peekExtraHeight: CGFloat = 15
    /// One line of a notification under the camera, like the song's name in the media peek.
    static let appNoticeExtraHeight: CGFloat = 30
    static let appNoticeMaxWidth: CGFloat = 500
    static let waveHoverExtraHeight: CGFloat = 8
    /// The spring for switching panels: quick, with a little overshoot, like NotchNook's.
    static let tabSpring = Animation.spring(duration: 0.45, bounce: 0.32, blendDuration: 0.25)

    var showsMediaPeek: Bool {
        guard isHovering, !isHoveringMediaControl, !isOpen, case .media = liveActivity else { return false }
        return services.media.nowPlaying != nil
    }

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
        if let request = services.airDrop.request { return .airdrop(request) }
        if let card = services.meeting.notchCard { return .copilotAnswer(card) }
        if let hud = services.system.hud { return .hud(hud) }
        if let alert = services.power.current { return .power(alert) }
        if let connection = services.connections.current { return .device(connection) }
        if let notice = services.notices.current {
            switch notice.style {
            // Every alert shows the one way, like an app notification; only progress and battery
            // banners keep their larger layout, since they draw a ring or a battery.
            case .banner: return notice.progress == nil && notice.battery == nil ? .appNotice(notice) : .banner(notice)
            case .app: return .appNotice(notice)
            case .compact: return .notice(notice)
            }
        }
        if isDropTargeted || isFileDragging { return .drop }
        return nil
    }

    /// Ongoing activities, most important first.
    private var ongoing: [LiveActivity] {
        var list: [LiveActivity] = []
        let waiting = services.agents.queue.count
        if waiting > 0 { list.append(.agent(waiting)) }
        if services.meeting.isRunning, let started = services.meeting.startedAt { list.append(.copilot(started)) }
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
            && (media.isSettledPlaying
                || (media.isPlaying && media.isSessionMedia)
                || (services.settings.mediaShowWhenPaused && media.isPausedSession)) {
            list.append(.media)
        }
        for activity in apps where activity.priority < 80 { list.append(.app(activity)) }
        if services.settings.lowBatteryActivity, let battery = services.system.battery, !battery.isCharging, battery.level <= 20 {
            list.append(.lowBattery(battery.level))
        }
        // The one picked in Live Activities owns the notch while it runs.
        if let key = services.activityFocus.key, let index = list.firstIndex(where: { $0.focusKey == key }), index > 0 {
            list.insert(list.remove(at: index), at: 0)
        }
        return list
    }

    /// Everything running now, in the order the closed notch would show it, for the Live Activities panel.
    var ongoingActivities: [LiveActivity] { ongoing }

    var liveActivity: LiveActivity {
        // Companion mode: on Macs with Apple's own Dynamic Island, the system shows live activities,
        // so MacIsland only shows what Apple's doesn't (drops, agent requests) and keeps its panels.
        if services.settings.companionMode {
            if isDropTargeted || isFileDragging { return .drop }
            let waiting = services.agents.queue.count
            return waiting > 0 ? .agent(waiting) : .none
        }
        return alert ?? ongoing.first ?? .none
    }

    /// The detached bubble: a second ongoing activity, shown only when no alert is on screen.
    var secondaryActivity: LiveActivity? {
        guard services.settings.twoActivities, !services.settings.companionMode, alert == nil else { return nil }
        // Only activities with something to draw in a small circle get the bubble; a low battery
        // shows as its banner instead, so the bubble never sits there empty.
        let list = ongoing.filter { activity in
            switch activity {
            case .media, .focus, .timer, .agent, .meeting, .app: true
            default: false
            }
        }
        guard let first = ongoing.first, let second = list.first(where: { $0 != first }) else { return nil }
        return second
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
        // Hover growth measured from NotchNook: the wave adds 8 pt of height and 17 pt of width,
        // the song's name peeking underneath adds 15 pt of height and the same width.
        let swell: CGFloat = (isHoveringMediaControl || showsMediaPeek) ? 0 : (isHovering ? 1 : 0)
        let activity = liveActivity
        // Both sides are as wide as the wider side's content plus the same margin on each side of it
        // (10 pt to the outer edge, 10 pt to the camera). The narrower side keeps the 10 pt from its
        // outer edge. Only the banner, which spans the whole notch, uses a fixed width.
        var wing: CGFloat
        if case .banner = activity { wing = activity.wing } else { wing = measuredWing(for: activity) }
        // The green and orange privacy dots sit after the trailing content, so make room for them too.
        if showsPrivacyDots { wing = wing == 0 ? 22 : wing + 20 }
        var height = base.height + swell * 3
        if case .banner = activity { height = base.height + Self.bannerExtraHeight }
        if case .copilotAnswer = activity {
            height = base.height + Self.copilotExtraHeight
            wing = max(wing, (Self.copilotWidth - base.width - NotchGeometry.closedTopRadius * 2) / 2)
        }
        if case .appNotice(let notice) = activity {
            height = base.height + Self.appNoticeExtraHeight
            let line = min(Self.appNoticeMaxWidth, max(340, Self.appNoticeLineWidth(notice) + (NotchGeometry.closedTopRadius + 18) * 2))
            wing = max(wing, (line - base.width - NotchGeometry.closedTopRadius * 2) / 2)
        }
        if case .airdrop = activity {
            // A card like the Dynamic Island's AirDrop request: wide enough for the name and both buttons.
            height = base.height + Self.airDropExtraHeight
            wing = max(wing, (Self.airDropWidth - base.width - NotchGeometry.closedTopRadius * 2) / 2)
        }
        // Hovering music peeks the song's name under the camera and grows the notch in both
        // directions, as NotchNook does, before it opens.
        var extraWidth: CGFloat = swell * 14
        if isHoveringMediaControl, case .media = activity {
            height = base.height + Self.waveHoverExtraHeight
            extraWidth = 17
        } else if showsMediaPeek {
            height = base.height + Self.peekExtraHeight
            extraWidth = 17
        }
        return CGSize(
            width: base.width + NotchGeometry.closedTopRadius * 2 + wing * 2 + extraWidth,
            height: height
        )
    }

    var bubbleDiameter: CGFloat { baseSize.height }

    var openSize: CGSize {
        geometry.openSize(scale: services.settings.size.scale, tab: isEditingWidgets ? .home : tab)
    }

    var currentSize: CGSize {
        isOpen ? openSize : closedSize
    }

    var animation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(duration: 0.5, bounce: 0.34, blendDuration: 0.3)
    }

    var visibleTabs: [NotchTab] { services.settings.tabs }

    // MARK: Actions

    func open(tab: NotchTab? = nil) {
        openHandler?(tab)
    }

    func close() {
        closeHandler?()
    }

    var searchHandler: (() -> Void)?

    /// Spotlight in the notch: the field takes the top row and results fill the panel.
    func openSearch() {
        searchHandler?()
    }

    func togglePin() {
        isPinned.toggle()
        pinnedByAgent = false
    }

    func selectTab(offset: Int) {
        let tabs = visibleTabs
        guard !tabs.isEmpty, let index = tabs.firstIndex(of: tab) else { return }
        let next = (index + offset + tabs.count) % tabs.count
        withAnimation(Self.tabSpring) { tab = tabs[next] }
    }

    /// A click on the closed notch: like a tap on the Dynamic Island, it goes to what the activity is about.
    func activate(_ activity: LiveActivity) {
        switch activity {
        case .appNotice(let notice) where notice.isMedia:
            services.notices.dismiss()
            open(tab: .media)
        case .banner(let notice), .notice(let notice), .appNotice(let notice):
            if let url = notice.fileURL {
                QuickLook.shared.show([url])
            } else if let app = notice.appURL {
                if app.isFileURL {
                    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                } else {
                    NSWorkspace.shared.open(app)
                }
                services.notices.dismiss()
            } else {
                open()
            }
        case .media: open(tab: .media)
        case .agent: open(tab: .agent)
        case .focus, .timer: open(tab: .timers)
        case .meeting: open(tab: .calendar)
        case .airdrop: break
        case .device: open(tab: .system)
        case .power: open(tab: .system)
        case .copilot, .copilotAnswer: open(tab: .meeting)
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

    // MARK: Fitting the content

    /// How far the closed notch has to reach on each side of the camera to fit what the activity
    /// shows, so a call clock, a countdown or a title never wraps or gets cut.
    func measuredWing(for activity: LiveActivity) -> CGFloat {
        let content = measuredContent(for: activity)
        guard content > 0 else { return 0 }
        // Never narrower than a leading icon, whichever side is wider decides.
        return max(content, Self.wing(fitting: 20))
    }

    /// The one sizing rule for everything that grows the closed notch sideways, now and later:
    /// both wings are as wide as the wider side's content plus the same margin on each side of it
    /// (10 pt to the outer edge, 10 pt to the camera); the narrower side keeps 10 pt from its edge.
    static func wing(fitting widths: CGFloat...) -> CGFloat {
        (widths.max() ?? 0) + ClosedNotchView.edgeMargin * 2
    }

    private func measuredContent(for activity: LiveActivity) -> CGFloat {
        let inset = ClosedNotchView.edgeMargin * 2
        switch activity {
        case .none, .banner, .airdrop, .copilotAnswer: return 0
        case .copilot: return Self.width("88:88") + inset
        case .device(let connection):
            return (AirPodsModel.kind(for: connection.symbol) != nil ? 28 : 22) + inset
        case .power(let alert):
            switch alert.kind {
            case .charging:
                return max(Self.width("Charging"), Self.width("\(alert.level)%") + 4 + PowerBattery.width) + inset
            case .low:
                return max(PowerBattery.width, Self.width("\(alert.level)% Battery")) + inset
            }
        case .hud(let hud) where hud.kind == .ringer:
            return max(18, Self.width(hud.muted ? "Silent" : "Ring")) + inset
        case .hud: return 58 + 7 + 22 + inset
        case .drop: return Self.width("Drop") + inset
        case .media: return 24 + inset
        case .agent(let count): return Self.width("\(count)") + 14 + inset
        case .notice(let notice): return min(170, Self.width(notice.title)) + inset
        case .appNotice(let notice): return max(20, AppNoticeStyle.accessory(for: notice).width) + inset
        case .focus: return Self.width(Self.clockTemplate(services.focus.remaining)) + inset
        case .timer:
            let remaining = services.timers.nextToFinish?.remaining(at: services.timers.tick) ?? 0
            return Self.width(Self.clockTemplate(remaining)) + inset
        case .meeting(let minutes): return Self.width("\(minutes)m") + inset
        case .lowBattery(let level): return max(Self.width("\(level)%"), 30) + inset
        case .app(let app):
            var trailing: CGFloat = 20
            if let started = app.startedAt {
                // Symbol, a little space, then the clock.
                trailing = 14 + 4 + Self.width(Self.clockTemplate(Date().timeIntervalSince(started)))
            } else if let ends = app.endsAt {
                trailing = Self.width(Self.clockTemplate(ends.timeIntervalSinceNow))
            } else if app.progress != nil {
                trailing = 16
            } else if let text = app.trailing {
                trailing = Self.width(text)
            }
            return max(20, trailing) + inset
        }
    }

    /// The notification's one line, title then body, at the size it's drawn.
    static func appNoticeLineWidth(_ notice: NoticeCenter.Notice) -> CGFloat {
        let body = AppNoticeStyle.line(for: notice)
        return width(body.title, size: 12, weight: .semibold) + (body.text.isEmpty ? 0 : 6 + width(body.text, size: 12, weight: .regular))
    }

    /// The clock's text with every digit as "8", so the width only changes when the format does (e.g. past an hour).
    static func clockTemplate(_ seconds: TimeInterval) -> String {
        String(formatClock(max(0, seconds)).map { $0.isNumber ? "8" : $0 })
    }

    nonisolated static func width(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .semibold) -> CGFloat {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        return ceil(measured) + 2
    }
}
