import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the closed notch shows on either side of the camera, highest priority first.
enum LiveActivity: Equatable {
    case none
    case hud(SystemMonitor.HUD)
    case notice(NoticeCenter.Notice)
    case drop
    case agent(Int)
    case focus
    case timer
    case meeting(Int)
    case media

    /// How far the activity reaches out on each side of the camera.
    var wing: CGFloat {
        switch self {
        case .none: 0
        case .hud: 58
        case .notice: 132
        case .drop: 72
        case .timer, .focus: 46
        default: 40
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

    init(geometry: NotchGeometry, services: Services) {
        self.geometry = geometry
        self.services = services
        tab = services.settings.tabs.first ?? .home
    }

    var liveActivity: LiveActivity {
        if let hud = services.system.hud { return .hud(hud) }
        if let notice = services.notices.current { return .notice(notice) }
        if isDropTargeted || isFileDragging { return .drop }
        let waiting = services.agents.queue.count
        if waiting > 0 { return .agent(waiting) }
        if services.focus.isRunning { return .focus }
        if services.timers.nextToFinish != nil { return .timer }
        if services.settings.meetingActivityEnabled, let minutes = services.calendar.minutesUntilNextEvent, minutes <= 5 {
            return .meeting(minutes)
        }
        if services.settings.mediaActivityEnabled && services.media.isPlaying { return .media }
        return .none
    }

    /// Displays without a notch only draw one if the setting asks for it, or there is something to show.
    var showsClosedBody: Bool {
        geometry.hasHardwareNotch || services.settings.showVirtualNotch || liveActivity != .none
    }

    var closedSize: CGSize {
        let base = geometry.closedSize
        let swell: CGFloat = isHovering ? 1 : 0
        return CGSize(
            width: base.width + NotchGeometry.closedTopRadius * 2 + liveActivity.wing * 2 + swell * 14,
            height: base.height + swell * 3
        )
    }

    var openSize: CGSize {
        geometry.openSize(scale: services.settings.size.scale)
    }

    var currentSize: CGSize {
        isOpen ? openSize : closedSize
    }

    var animation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(duration: 0.5, bounce: 0.24)
    }

    var visibleTabs: [NotchTab] { services.settings.tabs }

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

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let hasFiles = providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard hasFiles else { return false }
        services.shelf.add(providers: providers) { [weak self] in
            self?.open(tab: .shelf)
        }
        return true
    }
}
