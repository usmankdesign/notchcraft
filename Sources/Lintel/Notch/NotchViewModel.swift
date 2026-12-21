import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the closed notch shows on either side of the camera, highest priority first.
enum LiveActivity: Equatable {
    case none
    case drop
    case agent(Int)
    case focus
    case meeting(Int)
    case media
}

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var isOpen = false
    @Published var isPinned = false
    @Published var tab: NotchTab = .media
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
        tab = services.settings.tabs.first ?? .media
    }

    var liveActivity: LiveActivity {
        if isDropTargeted || isFileDragging { return .drop }
        let waiting = services.agents.queue.count
        if waiting > 0 { return .agent(waiting) }
        if services.focus.isRunning { return .focus }
        if let minutes = services.calendar.minutesUntilNextEvent, minutes <= 5 { return .meeting(minutes) }
        if services.media.isPlaying { return .media }
        return .none
    }

    /// Displays without a notch only draw one if the setting asks for it, or there is something to show.
    var showsClosedBody: Bool {
        geometry.hasHardwareNotch || services.settings.showVirtualNotch || liveActivity != .none
    }

    var closedSize: CGSize {
        let base = geometry.closedSize
        let wing: CGFloat
        switch liveActivity {
        case .none: wing = 0
        case .drop: wing = NotchGeometry.dropWing
        default: wing = NotchGeometry.activityWing
        }
        let swell: CGFloat = isHovering ? 1 : 0
        return CGSize(
            width: base.width + NotchGeometry.closedTopRadius * 2 + wing * 2 + swell * 14,
            height: base.height + swell * 3
        )
    }

    var currentSize: CGSize {
        isOpen ? geometry.openSize : closedSize
    }

    var animation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(duration: 0.5, bounce: 0.24)
    }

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

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let hasFiles = providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard hasFiles else { return false }
        services.shelf.add(providers: providers) { [weak self] in
            self?.open(tab: .shelf)
        }
        return true
    }
}
