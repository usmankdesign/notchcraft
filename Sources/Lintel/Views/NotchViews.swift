import SwiftUI
import UniformTypeIdentifiers

/// Hands every service to the notch views.
struct NotchContainerView: View {
    let services: Services
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        NotchRootView(vm: vm)
            .environmentObject(services.settings)
            .environmentObject(services.media)
            .environmentObject(services.calendar)
            .environmentObject(services.shelf)
            .environmentObject(services.agents)
            .environmentObject(services.focus)
            .environmentObject(services.clipboard)
    }
}

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel
    // Observed so the closed notch resizes when a live activity starts or ends.
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var calendar: CalendarService

    var body: some View {
        let size = vm.currentSize
        let shape = NotchShape(
            topRadius: vm.isOpen ? NotchGeometry.openTopRadius : NotchGeometry.closedTopRadius,
            bottomRadius: vm.isOpen ? NotchGeometry.openBottomRadius : NotchGeometry.closedBottomRadius
        )

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if vm.isOpen {
                    ExpandedNotchView(vm: vm)
                        .padding(.horizontal, NotchGeometry.openTopRadius)
                        .transition(.blurReplace)
                } else {
                    ClosedNotchView(vm: vm, activity: vm.liveActivity)
                        .transition(.blurReplace)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .background(
                shape
                    .fill(Color.black)
                    .shadow(color: .black.opacity(vm.isOpen ? 0.5 : 0), radius: 24, y: 12)
                    .shadow(color: .black.opacity(vm.isOpen ? 0.25 : 0), radius: 4, y: 2)
            )
            .contentShape(shape)
            .opacity(vm.isOpen || vm.showsClosedBody ? 1 : 0)
            .onDrop(of: [UTType.fileURL], isTargeted: $vm.isDropTargeted) { providers in
                vm.handleDrop(providers)
            }
            .onExitCommand { vm.close() }

            Spacer(minLength: 0)
        }
        .frame(width: vm.geometry.windowSize.width, height: vm.geometry.windowSize.height, alignment: .top)
        .animation(vm.animation, value: vm.isOpen)
        .animation(vm.animation, value: vm.liveActivity)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Closed

struct ClosedNotchView: View {
    @ObservedObject var vm: NotchViewModel
    let activity: LiveActivity
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var focus: FocusTimer

    var body: some View {
        let base = vm.geometry.closedSize
        HStack(spacing: 0) {
            leading
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: base.width)
            trailing
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, NotchGeometry.closedTopRadius)
        .frame(height: base.height)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private var leading: some View {
        switch activity {
        case .none:
            EmptyView()
        case .drop:
            Image(systemName: "tray.and.arrow.down.fill").foregroundStyle(Theme.accent)
        case .agent:
            Image(systemName: "terminal.fill").foregroundStyle(Theme.mint).symbolEffect(.pulse)
        case .focus:
            Image(systemName: "timer").foregroundStyle(Theme.mint)
        case .meeting:
            Image(systemName: "video.fill").foregroundStyle(Theme.accent)
        case .media:
            ArtworkView(image: media.artwork, size: 20, radius: 5)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch activity {
        case .none:
            EmptyView()
        case .drop:
            Text("Drop").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
        case .agent(let count):
            Text("\(count)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.mint))
        case .focus:
            Text(formatClock(focus.remaining))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        case .meeting(let minutes):
            Text("\(minutes)m").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
        case .media:
            EqualizerView(isPlaying: media.isPlaying)
        }
    }

    private var accessibilityText: String {
        switch activity {
        case .none: "Lintel"
        case .drop: "Drop files to add them to the shelf"
        case .agent(let count): "\(count) agent request waiting"
        case .focus: "Focus session, \(formatClock(focus.remaining)) left"
        case .meeting(let minutes): "Next event in \(minutes) minutes"
        case .media: "Now playing \(media.nowPlaying?.title ?? "")"
        }
    }
}

// MARK: - Open

struct ExpandedNotchView: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var shelf: ShelfStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .foregroundStyle(.white)
    }

    /// Tabs sit to the left of the camera, controls to its right.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(settings.tabs) { tab in
                    TabButton(tab: tab, isSelected: vm.tab == tab, badge: badge(for: tab)) {
                        withAnimation(.easeOut(duration: 0.15)) { vm.tab = tab }
                    }
                }
            }
            Spacer(minLength: vm.geometry.hasHardwareNotch ? vm.geometry.closedSize.width + 16 : 16)
            HStack(spacing: 6) {
                IconButton(
                    symbol: vm.isPinned ? "pin.fill" : "pin",
                    label: vm.isPinned ? "Unpin" : "Keep open",
                    size: 26,
                    tint: vm.isPinned ? Theme.accent : .white
                ) { vm.togglePin() }
                IconButton(symbol: "gearshape", label: "Settings", size: 26) {
                    NotificationCenter.default.post(name: .lintelOpenSettings, object: nil)
                }
            }
        }
        .frame(height: max(vm.geometry.closedSize.height, 30))
    }

    private func badge(for tab: NotchTab) -> Int {
        switch tab {
        case .agent: agents.queue.count
        case .shelf: shelf.items.count
        default: 0
        }
    }

    @ViewBuilder private var content: some View {
        switch vm.tab {
        case .media: MediaPanel()
        case .calendar: CalendarPanel()
        case .shelf: ShelfPanel(vm: vm)
        case .agent: AgentPanel()
        case .focus: FocusPanel()
        case .clipboard: ClipboardPanel()
        }
    }
}

struct TabButton: View {
    let tab: NotchTab
    let isSelected: Bool
    let badge: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tab.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? Color.black : Theme.secondary)
                .frame(width: 30, height: 26)
                .background(Capsule().fill(isSelected ? Color.white : Color.clear))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Circle()
                            .fill(tab == .agent ? Theme.mint : Theme.accent)
                            .frame(width: 7, height: 7)
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tab.title)
        .accessibilityLabel(badge > 0 ? "\(tab.title), \(badge)" : tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
