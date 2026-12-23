import AppKit
import SwiftUI

/// Widgets on the Lock Screen: what's playing with its controls, battery, the next event and the weather.
///
/// macOS doesn't let apps draw on the Lock Screen. Like Atoll, NotchNook and Alcove, MacIsland moves one
/// small window into a SkyLight space that sits above the lock screen, using private window-server calls
/// (the same ones as the open-source SkyLightWindow). Every call is looked up at run time; if a macOS
/// update removes one, the widgets simply don't appear. Off until you turn it on in Settings › Notch.
@MainActor
final class LockScreenController {
    private let services: Services
    private var widgetsPanel: NSPanel?
    private var lockPanel: NSPanel?
    private let lockState = LockState()
    private var observers: [NSObjectProtocol] = []

    init(services: Services) {
        self.services = services
    }

    /// Both windows are made and moved above the Lock Screen when the app starts, then stay there,
    /// invisible until needed: macOS won't let a window made after locking appear on the Lock Screen,
    /// which is why the padlock used to show up only after unlocking.
    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.locked() }
        })
        observers.append(center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlocked() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        prepare()
    }

    /// Shows the widgets and the padlock for a few seconds, without locking, so their place can be checked.
    func preview() {
        locked(force: true)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.unlocked()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.canBecomeVisibleWithoutLogin = true
        panel.level = NSWindow.Level(rawValue: Int(Int32.max - 2))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return panel
    }

    private func prepare() {
        let lock = makePanel()
        lock.contentView = NSHostingView(rootView: LockNotchView(state: lockState))
        lockPanel = lock

        let widgets = makePanel()
        widgets.alphaValue = 0
        widgets.contentView = NSHostingView(rootView: LockScreenWidgets()
            .environmentObject(services.media)
            .environmentObject(services.system)
            .environmentObject(services.calendar)
            .environmentObject(services.weather)
            .environmentObject(services.spectrum))
        widgetsPanel = widgets

        layout()
        for panel in [lock, widgets] {
            panel.orderFrontRegardless()
            SkyLight.shared.moveToLockScreenSpace(panel)
        }
    }

    private func layout() {
        guard let screen = NSScreen.screens.first else { return }
        let geometry = NotchGeometry(screen: screen)
        lockState.cameraWidth = geometry.closedSize.width
        lockState.height = geometry.closedSize.height
        let lockSize = CGSize(width: geometry.closedSize.width + NotchGeometry.closedTopRadius * 2 + 2 * 78, height: geometry.closedSize.height + 4)
        lockPanel?.setFrame(CGRect(x: screen.frame.midX - lockSize.width / 2, y: screen.frame.maxY - lockSize.height, width: lockSize.width, height: lockSize.height), display: true)

        let size = CGSize(width: 460, height: 96)
        let frame = screen.frame
        let y = services.settings.lockScreenWidgetsAtTop
            ? frame.maxY - frame.height * 0.36 - size.height
            : frame.minY + frame.height * 0.30
        widgetsPanel?.setFrame(CGRect(x: frame.midX - size.width / 2, y: y, width: size.width, height: size.height), display: true)
    }

    private func locked(force: Bool = false) {
        layout()
        for panel in [lockPanel, widgetsPanel].compactMap({ $0 }) {
            panel.orderFrontRegardless()
            SkyLight.shared.moveToLockScreenSpace(panel)
        }
        if services.settings.lockScreenNotch || force {
            lockState.unlocked = false
            lockState.visible = true
            withAnimation(.spring(duration: 0.5, bounce: 0.34)) { lockState.shown = true }
        }
        if services.settings.lockScreenWidgets || force, let widgetsPanel {
            widgetsPanel.ignoresMouseEvents = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.35
                widgetsPanel.animator().alphaValue = 1
            }
        }
    }

    private func unlocked() {
        if let widgetsPanel {
            widgetsPanel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                widgetsPanel.animator().alphaValue = 0
            }
        }
        guard lockState.shown else { return }
        // The padlock springs open, then the island folds back into the notch.
        withAnimation(.spring(duration: 0.4, bounce: 0.4)) { lockState.unlocked = true }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(.spring(duration: 0.45, bounce: 0.22)) { self?.lockState.shown = false }
            try? await Task.sleep(for: .milliseconds(480))
            if self?.lockState.shown == false { self?.lockState.visible = false }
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
        // 400 sits above the Lock Screen (300), where Notification Centre shows while locked.
        _ = unsafeBitCast(level, to: SpaceSetLevel.self)(connection, space, 400)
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
    /// Drawn at all; stays on while the island folds back into the camera, then goes off.
    @Published var visible = false
    @Published var cameraWidth: CGFloat = 180
    @Published var height: CGFloat = 32
}

/// The island for locking and unlocking: the notch grows out to the sides with a padlock on the
/// left, which springs open when you unlock, then folds back into the camera housing.
struct LockNotchView: View {
    @ObservedObject var state: LockState

    var body: some View {
        GeometryReader { proxy in
            let closed = state.cameraWidth + NotchGeometry.closedTopRadius * 2
            let word = state.unlocked ? "Unlocked" : "Locked"
            // Same rule as every other closed-notch activity: wings fit the wider side plus equal margins.
            let wing = NotchViewModel.wing(fitting: 14, NotchViewModel.width(word))
            let margin = NotchGeometry.closedTopRadius + ClosedNotchView.edgeMargin
            ZStack(alignment: .leading) {
                NotchShape(topRadius: NotchGeometry.closedTopRadius, bottomRadius: NotchGeometry.closedBottomRadius)
                    .fill(Color.black)
                Image(systemName: state.unlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 14)
                    .padding(.leading, margin)
                    .opacity(state.shown ? 1 : 0)
                    .scaleEffect(state.shown ? 1 : 0.5)
                // The word sits right of the camera, the same distance from the right edge as the padlock is from the left.
                Text(word)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.interpolate)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, margin)
                    .opacity(state.shown ? 1 : 0)
                    .scaleEffect(state.shown ? 1 : 0.5, anchor: .trailing)
            }
            .frame(width: state.shown ? min(proxy.size.width, closed + wing * 2) : closed, height: proxy.size.height)
            .frame(maxWidth: .infinity)
            // Invisible when idle, so the window can wait above the Lock Screen without showing.
            .opacity(state.visible ? 1 : 0)
        }
    }
}
