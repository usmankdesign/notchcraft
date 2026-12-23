import AppKit
import SwiftUI

/// Widgets on the Lock Screen: what's playing with its controls, battery, the next event and the weather.
///
/// macOS doesn't let apps draw on the Lock Screen. Like Atoll, NotchNook and Alcove, Notchcraft moves one
/// small window into a SkyLight space that sits above the lock screen, using private window-server calls
/// (the same ones as the open-source SkyLightWindow). Every call is looked up at run time; if a macOS
/// update removes one, the widgets simply don't appear. Off until you turn it on in Settings › Notch.
@MainActor
final class LockScreenController {
    private let services: Services
    private var panel: NSPanel?
    private var lockPanel: NSPanel?
    private let lockState = LockState()
    private var observers: [NSObjectProtocol] = []

    init(services: Services) {
        self.services = services
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.locked() }
        })
        observers.append(center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlocked() }
        })
    }

    /// Shows the widgets for a few seconds, without locking, so their place can be checked.
    func preview() {
        show()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.unlocked()
        }
    }

    private func locked() {
        showLockNotch()
        guard services.settings.lockScreenWidgets else { return }
        show()
    }

    /// The notch on the Lock Screen: a padlock, like the iPhone's Dynamic Island while it's locked.
    private func showLockNotch() {
        guard services.settings.lockScreenNotch, let screen = NSScreen.screens.first else { return }
        let geometry = NotchGeometry(screen: screen)
        let size = CGSize(width: geometry.closedSize.width + NotchGeometry.closedTopRadius * 2 + 2 * 44, height: geometry.closedSize.height + 6)
        let rect = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        let panel = lockPanel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(rect, display: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        lockState.unlocked = false
        lockState.shown = false
        panel.contentView = NSHostingView(rootView: LockNotchView(state: lockState, cameraWidth: geometry.closedSize.width))
        panel.orderFrontRegardless()
        lockPanel = panel
        SkyLight.shared.moveToLockScreenSpace(panel)
        withAnimation(.spring(duration: 0.5, bounce: 0.34)) { lockState.shown = true }
    }

    private func show() {
        guard let screen = NSScreen.screens.first else { return }
        let size = CGSize(width: 460, height: 96)
        let frame = screen.frame
        let y = services.settings.lockScreenWidgetsAtTop
            ? frame.maxY - frame.height * 0.36 - size.height
            : frame.minY + frame.height * 0.30
        let rect = CGRect(x: frame.midX - size.width / 2, y: y, width: size.width, height: size.height)

        let panel = self.panel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(rect, display: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let root = LockScreenWidgets()
            .environmentObject(services.media)
            .environmentObject(services.system)
            .environmentObject(services.calendar)
            .environmentObject(services.weather)
            .environmentObject(services.spectrum)
        panel.contentView = NSHostingView(rootView: root)
        panel.orderFrontRegardless()
        self.panel = panel
        SkyLight.shared.moveToLockScreenSpace(panel)
    }

    private func unlocked() {
        panel?.orderOut(nil)
        guard let lockPanel, lockPanel.isVisible else { return }
        // The padlock springs open, then the island folds back into the notch.
        withAnimation(.spring(duration: 0.4, bounce: 0.4)) { lockState.unlocked = true }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) { self?.lockState.shown = false }
            try? await Task.sleep(for: .milliseconds(420))
            self?.lockPanel?.orderOut(nil)
        }
    }
}

/// The private window-server calls that put a window above the Lock Screen.
@MainActor
final class SkyLight {
    static let shared = SkyLight()

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SpaceSetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private var connection: Int32 = 0
    private var space: Int32 = 0
    private var addWindows: AddWindows?

    private init() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let main = dlsym(handle, "SLSMainConnectionID"),
              let create = dlsym(handle, "SLSSpaceCreate"),
              let level = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(handle, "SLSShowSpaces"),
              let add = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces")
        else { return }
        connection = unsafeBitCast(main, to: MainConnection.self)()
        space = unsafeBitCast(create, to: SpaceCreate.self)(connection, 1, 0)
        _ = unsafeBitCast(level, to: SpaceSetLevel.self)(connection, space, 100)
        _ = unsafeBitCast(show, to: ShowSpaces.self)(connection, [space] as CFArray)
        addWindows = unsafeBitCast(add, to: AddWindows.self)
    }

    var isAvailable: Bool { addWindows != nil && space != 0 }

    func moveToLockScreenSpace(_ window: NSWindow) {
        guard let addWindows, space != 0 else { return }
        _ = addWindows(connection, space, [window.windowNumber] as CFArray, 7)
    }
}

struct LockScreenWidgets: View {
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var system: SystemMonitor
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var weather: WeatherService

    var body: some View {
        HStack(spacing: 14) {
            if let track = media.nowPlaying {
                ArtworkView(image: media.artwork, size: 60, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    HStack(spacing: 18) {
                        control("backward.fill") { media.previous() }
                        control(track.isPlaying ? "pause.fill" : "play.fill", size: 18) { media.playPause() }
                        control("forward.fill") { media.next() }
                        EqualizerView(isPlaying: track.isPlaying, tint: .white.opacity(0.7), height: 12)
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 4)
            } else {
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
                Text("Nothing playing").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 4)
            }
            VStack(alignment: .trailing, spacing: 5) {
                if let battery = system.battery {
                    Label("\(battery.level)%", systemImage: battery.isCharging ? "battery.100percent.bolt" : "battery.75percent")
                }
                if let now = weather.current {
                    Label("\(Int(now.temperature.rounded()))°", systemImage: WeatherService.symbol(for: now.code))
                }
                if let next = calendar.events.first(where: { $0.end > Date() }) {
                    Text(next.title).lineLimit(1).frame(maxWidth: 130, alignment: .trailing)
                    Text(next.start.formatted(date: .omitted, time: .shortened)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .font(.system(size: 11, weight: .medium))
            .labelStyle(.titleAndIcon)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black.opacity(0.25)))
        )
        .environment(\.colorScheme, .dark)
    }

    private func control(_ symbol: String, size: CGFloat = 14, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


@MainActor
final class LockState: ObservableObject {
    @Published var shown = false
    @Published var unlocked = false
}

/// The island on the Lock Screen: the notch grows out to the sides with a padlock on the left,
/// which opens when you unlock.
struct LockNotchView: View {
    @ObservedObject var state: LockState
    let cameraWidth: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = state.shown ? proxy.size.width : cameraWidth + NotchGeometry.closedTopRadius * 2
            ZStack(alignment: .leading) {
                NotchShape(topRadius: NotchGeometry.closedTopRadius, bottomRadius: NotchGeometry.closedBottomRadius)
                    .fill(Color.black)
                Image(systemName: state.unlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.leading, NotchGeometry.closedTopRadius + 12)
                    .opacity(state.shown ? 1 : 0)
                    .scaleEffect(state.shown ? 1 : 0.5)
            }
            .frame(width: width, height: proxy.size.height)
            .frame(maxWidth: .infinity)
        }
    }
}
