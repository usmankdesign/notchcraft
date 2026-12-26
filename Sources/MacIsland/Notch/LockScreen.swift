import AppKit
import SwiftUI

/// Widgets on the Lock Screen, drawn like iOS's: a row of accessory widgets (weather gauge, Up Next, the date)
/// and the Now Playing card with its scrubber and controls.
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
            .environmentObject(services.spectrum)
            .environmentObject(services.settings))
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

        let size = LockScreenWidgets.size
        let frame = screen.frame
        let y = services.settings.lockScreenWidgetsAtTop
            ? frame.maxY - frame.height * 0.33 - size.height
            : frame.minY + frame.height * 0.16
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

/// The Lock Screen, the iOS way: accessory widgets in a row, then the Now Playing card.
/// White on frosted glass, no battery (macOS shows it already), and nothing when there's nothing to say.
struct LockScreenWidgets: View {
    static let size = CGSize(width: 372, height: 268)

    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var weather: WeatherService
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                if let now = weather.current { WeatherGauge(now: now) }
                UpNextWidget(event: nextEvent)
                DateWidget()
            }
            .frame(height: 64)
            if let track = media.nowPlaying {
                LockNowPlaying(track: track)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: settings.lockScreenWidgetsAtTop ? .top : .bottom)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.spring(duration: 0.4, bounce: 0.2), value: media.nowPlaying?.title)
    }

    private var nextEvent: UpcomingEvent? {
        calendar.events.first { $0.end > Date() && !$0.isAllDay } ?? calendar.events.first { $0.end > Date() }
    }
}

/// The frosted look of every Lock Screen piece: a light blur, a faint tint, a hairline edge.
private struct LockGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(shape.fill(.ultraThinMaterial))
            .background(shape.fill(Color.white.opacity(0.06)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .clipShape(shape)
    }
}

/// A circular weather gauge like iOS's: the temperature in the middle, the day's low to high around it.
private struct WeatherGauge: View {
    let now: WeatherService.Current

    var body: some View {
        let span = max(1, now.high - now.low)
        let value = min(1, max(0, (now.temperature - now.low) / span))
        ZStack {
            Circle()
                .trim(from: 0.12, to: 0.88)
                .stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
            Circle()
                .trim(from: 0.12, to: 0.12 + 0.76 * value)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
            VStack(spacing: 0) {
                Image(systemName: WeatherService.symbol(for: now.code))
                    .font(.system(size: 11, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text("\(Int(now.temperature.rounded()))°")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            HStack {
                Text("\(Int(now.low.rounded()))")
                Spacer()
                Text("\(Int(now.high.rounded()))")
            }
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.7))
            .padding(.horizontal, 9)
            .offset(y: 21)
        }
        .padding(5)
        .frame(width: 64, height: 64)
        .modifier(LockGlass(shape: Circle()))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Int(now.temperature.rounded())) degrees, \(WeatherService.describe(now.code)), low \(Int(now.low.rounded())), high \(Int(now.high.rounded()))")
    }
}

/// The next event, like iOS's rectangular Calendar widget.
private struct UpNextWidget: View {
    let event: UpcomingEvent?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "calendar").font(.system(size: 10, weight: .bold))
                Text(caption).font(.system(size: 10.5, weight: .bold))
            }
            .foregroundStyle(Color.white.opacity(0.75))
            if let event {
                Text(event.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(time(for: event))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            } else {
                Text("No more events")
                    .font(.system(size: 14, weight: .semibold))
                Text("Enjoy the rest of your day")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .modifier(LockGlass(shape: RoundedRectangle(cornerRadius: Radius.card, style: .continuous)))
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        guard let event else { return "UP NEXT" }
        if event.start <= Date() { return "NOW" }
        if Calendar.current.isDateInToday(event.start) { return "UP NEXT" }
        if Calendar.current.isDateInTomorrow(event.start) { return "TOMORROW" }
        return event.start.formatted(.dateTime.weekday(.abbreviated)).uppercased()
    }

    private func time(for event: UpcomingEvent) -> String {
        if event.isAllDay { return "All day" }
        let minutes = Int(event.start.timeIntervalSinceNow / 60)
        if event.start > Date(), minutes < 60 { return "in \(max(1, minutes)) min" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}

/// The day and date in a circle, like the Calendar app's circular widget.
private struct DateWidget: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: -1) {
                Text(context.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.red)
                Text(context.date.formatted(.dateTime.day()))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 64, height: 64)
            .modifier(LockGlass(shape: Circle()))
        }
    }
}

/// The Now Playing card, as on the iPhone's Lock Screen: artwork and song, a scrubber with the
/// time gone and left, and the three controls.
private struct LockNowPlaying: View {
    let track: NowPlaying
    @EnvironmentObject private var media: MediaController

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ArtworkView(image: media.artwork, size: 50, radius: Radius.sm)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.7)).lineLimit(1)
                }
                Spacer(minLength: 6)
                EqualizerView(isPlaying: track.isPlaying, tint: Color.white.opacity(0.85), height: 14, bars: 4)
                    .frame(width: 22)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let position = media.position(at: context.date)
                let duration = max(1, track.duration)
                VStack(spacing: 5) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(Color.white.opacity(0.9))
                                .frame(width: max(5, proxy.size.width * min(1, position / duration)))
                        }
                    }
                    .frame(height: 5)
                    HStack {
                        Text(formatClock(position))
                        Spacer()
                        Text("-" + formatClock(max(0, duration - position)))
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.6))
                }
            }
            HStack {
                Spacer()
                control("backward.fill", size: 22) { media.previous() }
                Spacer()
                control(track.isPlaying ? "pause.fill" : "play.fill", size: 30) { media.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                control("forward.fill", size: 22) { media.next() }
                Spacer()
            }
        }
        .padding(16)
        .modifier(LockGlass(shape: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous)))
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 48, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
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
