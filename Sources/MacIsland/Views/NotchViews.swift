import SwiftUI
import UniformTypeIdentifiers

/// Hands every service to the notch views.
struct NotchContainerView: View {
    let services: Services
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        NotchRootView(vm: vm)
            .withServices(services)
    }
}

extension View {
    /// Every service the notch's views read, for the notch itself and for panels opened in a window.
    func withServices(_ services: Services) -> some View {
        self
            .environmentObject(services.settings)
            .environmentObject(services.media)
            .environmentObject(services.calendar)
            .environmentObject(services.shelf)
            .environmentObject(services.agents)
            .environmentObject(services.focus)
            .environmentObject(services.timers)
            .environmentObject(services.clipboard)
            .environmentObject(services.notes)
            .environmentObject(services.launch)
            .environmentObject(services.system)
            .environmentObject(services.notices)
            .environmentObject(services.events)
            .environmentObject(services.activities)
            .environmentObject(services.stats)
            .environmentObject(services.weather)
            .environmentObject(services.toggles)
            .environmentObject(services.shortcuts)
            .environmentObject(services.reminders)
            .environmentObject(services.batteries)
            .environmentObject(services.spectrum)
            .environmentObject(services.aiUsage)
            .environmentObject(services.lyrics)
            .environmentObject(services.dictation)
            .environmentObject(services.airDrop)
            .environmentObject(services.connections)
            .environmentObject(services.power)
            .environmentObject(services.meeting)
            .environmentObject(services.activityFocus)
            .environmentObject(services.coding)
            .environmentObject(services.health)
            .environmentObject(services.pulls)
            .environmentObject(services.mirror)
    }
}

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel
    // Observed so the closed notch resizes when a live activity starts or ends.
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var timers: QuickTimers
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var system: SystemMonitor
    @EnvironmentObject private var notices: NoticeCenter
    @EnvironmentObject private var events: SystemEvents
    @EnvironmentObject private var airDrop: AirDropRequests
    @EnvironmentObject private var connections: DeviceConnections
    @EnvironmentObject private var power: PowerAlerts
    @EnvironmentObject private var meeting: MeetingCopilot
    @EnvironmentObject private var activityFocus: ActivityFocus

    var body: some View {
        let size = vm.currentSize
        // The open notch widens or narrows to fit each panel, like Apple's own expansions.
        let shape = NotchShape(
            topRadius: vm.isOpen ? NotchGeometry.openTopRadius : NotchGeometry.closedTopRadius,
            bottomRadius: vm.isOpen ? NotchGeometry.openBottomRadius : bottomRadius
        )
        let glass = vm.isOpen && settings.style == .glass
        let activity = vm.liveActivity
        let secondary = vm.isOpen ? nil : vm.secondaryActivity

        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: NotchViewModel.bubbleGap) {
                // Keeps the notch centred when the detached bubble shows on the right.
                if secondary != nil {
                    Color.clear.frame(width: vm.bubbleDiameter, height: 1)
                }

                ZStack(alignment: .top) {
                    if vm.isOpen {
                        ExpandedNotchView(vm: vm)
                            .padding(.horizontal, NotchGeometry.openSideInset)
                            .transition(.blurReplace)
                    } else {
                        ClosedNotchView(vm: vm, activity: activity)
                            .transition(.blurReplace)
                            .contentShape(Rectangle())
                            .onTapGesture { vm.activate(activity) }
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                // Switching panels springs the width like NotchNook and the Dynamic Island,
                // while the old panel blurs out and the new one blurs in.
                .animation(NotchViewModel.tabSpring, value: vm.tab)
                .animation(.spring(duration: 0.38, bounce: 0.36, blendDuration: 0.2), value: vm.showsMediaPeek)
                .background {
                    if glass {
                        Color.black.opacity(0.28).notchGlass(in: shape)
                    } else {
                        Color.black
                    }
                }
                .clipShape(shape)
                .overlay {
                    if glass {
                        shape.stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    }
                }
                .background(
                    shape
                        .fill(Color.black.opacity(glass ? 0.01 : 1))
                        .shadow(color: .black.opacity(vm.isOpen ? 0.5 : 0), radius: 24, y: 12)
                        .shadow(color: .black.opacity(vm.isOpen ? 0.25 : 0), radius: 4, y: 2)
                )
                .contentShape(shape)
                .opacity(vm.isOpen || vm.showsClosedBody ? 1 : 0)
                .onDrop(of: [UTType.fileURL], isTargeted: $vm.isDropTargeted) { providers in
                    vm.handleDrop(providers)
                }
                .onExitCommand { vm.close() }
                .contextMenu {
                    Button("Check for Updates…") {
                        NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                        NotificationCenter.default.post(name: .macislandShowPane, object: SettingsPane.about.rawValue)
                        vm.services.updater.check()
                    }
                    let running = vm.ongoingActivities.filter { $0.focusKey != nil }
                    if running.count > 1 {
                        Menu("Keep in the Notch") {
                            ForEach(Array(running.enumerated()), id: \.offset) { _, activity in
                                let key = activity.focusKey ?? ""
                                Button((activityFocus.key == key ? "✓ " : "") + activity.menuTitle) { activityFocus.toggle(key) }
                            }
                        }
                    }
                    Button("Edit Widgets") {
                        vm.isPinned = true
                        withAnimation(.spring(duration: 0.35, bounce: 0.3)) { vm.tab = .home; vm.isEditingWidgets = true }
                    }
                    if !vm.services.settings.profiles.isEmpty {
                        Menu("Profile") {
                            ForEach(vm.services.settings.profiles) { profile in
                                Button((vm.services.settings.activeProfile == profile.name ? "✓ " : "") + profile.name) { vm.services.settings.apply(profile) }
                            }
                        }
                    }
                    Button("Settings…") { NotificationCenter.default.post(name: .macislandOpenSettings, object: nil) }
                    Divider()
                    Button("Quit MacIsland") { NSApp.terminate(nil) }
                }

                if let secondary {
                    MinimalBubble(vm: vm, activity: secondary)
                        .transition(.scale(scale: 0.3, anchor: .leading).combined(with: .opacity))
                }
            }

            if vm.isOpen {
                TabDock(vm: vm)
                    .padding(.top, NotchGeometry.dockGap)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.6, anchor: .top).combined(with: .opacity).animation(vm.animation.delay(0.06)),
                        removal: .scale(scale: 0.6, anchor: .top).combined(with: .opacity)
                    ))
            }

            Spacer(minLength: 0)
        }
        .frame(width: vm.geometry.windowSize.width, height: vm.geometry.windowSize.height, alignment: .top)
        .animation(vm.animation, value: vm.isOpen)
        .animation(vm.animation, value: activity)
        .animation(vm.animation, value: secondary)
        .animation(vm.animation, value: settings.size)
        .animation(vm.animation, value: vm.showsPrivacyDots)
        .environment(\.colorScheme, .dark)
    }

    private var bottomRadius: CGFloat {
        if case .banner = vm.liveActivity { return 22 }
        if case .airdrop = vm.liveActivity { return 30 }
        if case .copilotAnswer = vm.liveActivity { return 30 }
        if case .appNotice = vm.liveActivity { return 20 }
        return NotchGeometry.closedBottomRadius
    }
}

/// The detached second activity, a small black circle beside the notch.
struct MinimalBubble: View {
    @ObservedObject var vm: NotchViewModel
    let activity: LiveActivity
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var timers: QuickTimers

    var body: some View {
        let diameter = vm.bubbleDiameter
        ZStack {
            Circle().fill(Color.black)
            content
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onTapGesture { vm.activate(activity) }
        .help("Show")
    }

    @ViewBuilder private var content: some View {
        let inner = vm.bubbleDiameter * 0.62
        switch activity {
        case .media:
            ArtworkView(image: media.artwork, size: inner, radius: inner / 2)
        case .focus:
            ProgressRing(progress: focus.progress, tint: Theme.mint, lineWidth: 2.5)
                .frame(width: inner, height: inner)
        case .timer:
            if let next = timers.nextToFinish {
                ProgressRing(progress: 1 - next.remaining(at: timers.tick) / max(1, next.duration), tint: Theme.orange, lineWidth: 2.5)
                    .frame(width: inner, height: inner)
            }
        case .agent:
            Image(systemName: "terminal.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.mint)
        case .meeting:
            Image(systemName: "video.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
        case .app(let activity):
            if let progress = activity.progress {
                ProgressRing(progress: progress, tint: Theme.tint(activity.tint), lineWidth: 2.5)
                    .frame(width: inner, height: inner)
            } else if let icon = activity.appIcon {
                Image(nsImage: icon).resizable().frame(width: inner, height: inner)
            } else {
                Image(systemName: activity.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tint(activity.tint))
            }
        case .lowBattery(let level):
            ZStack {
                ProgressRing(progress: Double(level) / 100, tint: level <= 10 ? Theme.red : Theme.orange, lineWidth: 2.5)
                Text("\(level)").font(.system(size: 8, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .frame(width: inner, height: inner)
        default:
            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(Theme.secondary)
        }
    }
}

struct ProgressRing: View {
    let progress: Double
    let tint: Color
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.linear(duration: 0.5), value: progress)
    }
}

// MARK: - Closed

struct ClosedNotchView: View {
    @ObservedObject var vm: NotchViewModel
    let activity: LiveActivity
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var timers: QuickTimers
    @EnvironmentObject private var events: SystemEvents
    @EnvironmentObject private var activities: ActivityCenter

    /// The same distance from both outer edges to the content.
    static let edgeMargin: CGFloat = 10

    /// Each side's fixed width, so neither side's content can push the other off.
    private var wingWidth: CGFloat {
        max(0, (vm.closedSize.width - NotchGeometry.closedTopRadius * 2 - vm.baseSize.width) / 2)
    }

    var body: some View {
        let base = vm.baseSize
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Both sides keep the same margin from the notch's outer edges, so the left and
                // right content mirror each other exactly.
                leading
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, Self.edgeMargin)
                    .frame(width: wingWidth, alignment: .leading)
                Color.clear.frame(width: base.width)
                HStack(spacing: 6) {
                    trailing
                        .lineLimit(1)
                        .fixedSize()
                    if vm.showsPrivacyDots { privacyDots }
                }
                .padding(.trailing, Self.edgeMargin)
                .frame(width: wingWidth, alignment: .trailing)
            }
            // On the wave hover the row grows with the notch, so the artwork and play/pause stay centred.
            .frame(height: base.height + (vm.isHoveringMediaControl ? NotchViewModel.waveHoverExtraHeight : 0))

            if vm.showsMediaPeek, let track = media.nowPlaying {
                MarqueeText(text: track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 12)
                    .frame(height: NotchViewModel.peekExtraHeight, alignment: .top)
                    .offset(y: -2)
                    .transition(.blurReplace.combined(with: .opacity))
            }
            if case .copilotAnswer(let card) = activity {
                CopilotAnswerCard(card: card)
                    .padding(.horizontal, 16)
                    .frame(height: NotchViewModel.copilotExtraHeight, alignment: .top)
                    .transition(.blurReplace)
            }
            if case .airdrop(let request) = activity {
                AirDropCard(request: request)
                    .padding(.horizontal, 14)
                    .frame(height: NotchViewModel.airDropExtraHeight, alignment: .top)
                    .transition(.blurReplace)
            }
            if case .appNotice(let notice) = activity {
                // 7 pt under the camera's notch, and a little more below it, so the line sits clear of the curve.
                AppNoticeLine(notice: notice)
                    .id(notice.id)
                    .padding(.horizontal, 18)
                    .padding(.top, 7)
                    .frame(height: NotchViewModel.appNoticeExtraHeight, alignment: .top)
                    .transition(.opacity)
            }
            if case .banner(let notice) = activity {
                BannerContent(notice: notice)
                    .padding(.horizontal, NotchGeometry.closedTopRadius + 14)
                    .frame(height: NotchViewModel.bannerExtraHeight - 6, alignment: .top)
                    .transition(.blurReplace)
            }
        }
        .padding(.horizontal, NotchGeometry.closedTopRadius)
        .frame(height: vm.closedSize.height, alignment: .top)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    /// Green for the camera, orange for the microphone, as on iPhone and in Control Center.
    private var privacyDots: some View {
        HStack(spacing: 3) {
            if events.cameraInUse { Circle().fill(Theme.mint).frame(width: 6, height: 6) }
            if events.microphoneInUse { Circle().fill(Theme.orange).frame(width: 6, height: 6) }
        }
        .accessibilityLabel(events.cameraInUse ? "Camera in use" : "Microphone in use")
    }

    @ViewBuilder private var leading: some View {
        switch activity {
        case .none:
            EmptyView()
        case .hud(let hud):
            Image(systemName: hudSymbol(hud))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(hud.kind == .ringer && hud.muted ? Theme.silent : (hud.kind == .brightness ? Color(white: 0.95) : .white))
                .symbolEffect(.bounce, value: hud.id)
                .frame(width: 18)
        case .notice(let notice):
            Image(systemName: notice.symbol)
                .foregroundStyle(Theme.tint(notice.tint))
                .symbolEffect(.bounce, value: notice.id)
        case .banner:
            EmptyView()
        case .appNotice(let notice):
            AppNoticeIcon(notice: notice)
                .id(notice.id)
        case .copilot:
            RecordingDot()
        case .copilotAnswer:
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.accent)
        case .power(let alert):
            switch alert.kind {
            case .charging:
                Text("Charging").foregroundStyle(.white)
            case .low:
                PowerBattery(level: alert.level, charging: false)
            }
        case .device(let connection):
            SpinningDeviceGlyph(symbol: connection.symbol)
                .id(connection.id)
        case .airdrop:
            Image(nsImage: AirDropRequests.airDropIcon)
                .resizable()
                .frame(width: 24, height: 24)
        case .drop:
            Image(systemName: "tray.and.arrow.down.fill").foregroundStyle(Theme.accent)
        case .agent:
            Image(systemName: "terminal.fill").foregroundStyle(Theme.mint).symbolEffect(.pulse)
        case .focus:
            // Like iPhone's timer Live Activity: a ring that empties, with the phase inside.
            ZStack {
                ProgressRing(progress: 1 - focus.progress, tint: focus.phase == .focus ? Theme.mint : Theme.blue, lineWidth: 2.2)
                Image(systemName: focus.phase == .focus ? "brain.head.profile" : "cup.and.saucer.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(focus.phase == .focus ? Theme.mint : Theme.blue)
            }
            .frame(width: 17, height: 17)
            .opacity(focus.isRunning ? 1 : 0.55)
        case .timer:
            Image(systemName: "timer").foregroundStyle(Theme.accent)
        case .meeting:
            Image(systemName: "video.fill").foregroundStyle(Theme.accent)
        case .media:
            ArtworkView(image: media.artwork ?? media.appIcon(), size: 20, radius: 6)
        case .app(let activity):
            if let icon = activity.appIcon {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: activity.symbol).foregroundStyle(Theme.tint(activity.tint))
            }
        case .lowBattery(let level):
            Text("\(level)%")
                .monospacedDigit()
                .foregroundStyle(level <= 10 ? Theme.red : Theme.yellow)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch activity {
        case .none:
            EmptyView()
        case .hud(let hud):
            if hud.kind == .ringer {
                Text(hud.muted ? "Silent" : "Ring")
                    .fontWeight(.semibold)
                    .foregroundStyle(hud.muted ? Theme.silent : .white)
                    .contentTransition(.interpolate)
            } else {
                HUDBar(level: hud.muted ? 0 : hud.level, kind: hud.kind)
            }
        case .notice(let notice):
            Text(notice.title)
                .lineLimit(1)
                .foregroundStyle(.white)
                .frame(maxWidth: 118, alignment: .trailing)
        case .banner, .airdrop:
            EmptyView()
        case .appNotice(let notice):
            AppNoticeAccessory(notice: notice)
                .id(notice.id)
        case .copilot(let started):
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(formatClock(context.date.timeIntervalSince(started)))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
        case .copilotAnswer(let card):
            if card.isLoading { ProgressView().controlSize(.mini) } else { EmptyView() }
        case .device(let connection):
            DeviceBatteryRing(connection: connection)
        case .power(let alert):
            switch alert.kind {
            case .charging:
                HStack(spacing: 4) {
                    Text("\(alert.level)%")
                        .monospacedDigit()
                        .foregroundStyle(PowerBattery.tint(level: alert.level, charging: true))
                    PowerBattery(level: alert.level, charging: true)
                }
            case .low:
                Text("\(alert.level)% Battery").foregroundStyle(.white)
            }
        case .drop:
            Text("Drop").foregroundStyle(Theme.accent)
        case .agent(let count):
            Text("\(count)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.mint))
        case .focus:
            Text(formatClock(focus.remaining))
                .monospacedDigit()
                .foregroundStyle(focus.phase == .focus ? Theme.mint : Theme.blue)
                .opacity(focus.isRunning ? 1 : 0.55)
                .contentTransition(.numericText(countsDown: true))
        case .timer:
            if let next = timers.nextToFinish {
                Text(formatClock(next.remaining(at: timers.tick)))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
        case .meeting(let minutes):
            Text("\(minutes)m").monospacedDigit().foregroundStyle(Theme.accent)
        case .media:
            ZStack {
                if vm.isHoveringMediaControl {
                    // Hovering the wave turns it into play/pause, without opening the notch.
                    Button { media.playPause() } label: {
                        Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(.blurReplace.combined(with: .scale(0.7)))
                } else {
                    EqualizerView(
                        isPlaying: media.isPlaying,
                        tint: vm.services.settings.waveUsesArtworkColor ? media.artworkTint : Color(white: 0.62),
                        height: 11,
                        bars: 4
                    )
                    .transition(.blurReplace)
                }
            }
            .frame(width: 24)
            .animation(.spring(duration: 0.3, bounce: 0.38, blendDuration: 0.2), value: vm.isHoveringMediaControl)
        case .app(let activity):
            AppActivityTrailing(activity: activity, now: activities.tick)
        case .lowBattery(let level):
            BatteryShape(level: level, charging: false)
                .scaleEffect(0.6)
                .frame(width: 28, height: 14)
        }
    }

    private func hudSymbol(_ hud: SystemMonitor.HUD) -> String {
        switch hud.kind {
        case .brightness:
            return hud.level < 0.33 ? "sun.min.fill" : "sun.max.fill"
        case .ringer:
            return hud.muted ? "bell.slash.fill" : "bell.fill"
        case .volume:
            if hud.muted || hud.level <= 0.001 { return "speaker.slash.fill" }
            if hud.level < 0.33 { return "speaker.wave.1.fill" }
            if hud.level < 0.66 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    private var accessibilityText: String {
        switch activity {
        case .none: "MacIsland"
        case .hud(let hud): hud.kind == .ringer ? (hud.muted ? "Silent" : "Ring") : "\(hud.kind == .volume ? "Volume" : "Brightness") \(Int(hud.level * 100)) percent"
        case .notice(let notice): notice.title
        case .airdrop(let request): "AirDrop from \(request.sender)"
        case .copilot: "Taking meeting notes"
        case .copilotAnswer(let card): "Suggested answer: \(card.text)"
        case .power(let alert):
            alert.kind == .charging ? "Charging, \(alert.level) percent" : "\(alert.level) percent battery"
        case .device(let connection): connection.battery.map { "\(connection.name) connected, \($0) percent" } ?? "\(connection.name) connected"
        case .banner(let notice): [notice.title, notice.detail].compactMap { $0 }.joined(separator: ", ")
        case .appNotice(let notice): [notice.source, notice.title, notice.detail].compactMap { $0 }.joined(separator: ", ")
        case .drop: "Drop files to add them to the shelf"
        case .agent(let count): "\(count) agent request waiting"
        case .focus: "\(focus.phase.title), \(formatClock(focus.remaining)) left"
        case .timer: "Timer running"
        case .meeting(let minutes): "Next event in \(minutes) minutes"
        case .media: "Now playing \(media.nowPlaying?.title ?? "")"
        case .app(let activity): [activity.title, activity.subtitle].compactMap { $0 }.joined(separator: ", ")
        case .lowBattery(let level): "Battery low, \(level) percent"
        }
    }
}

/// The expanded alert, like the Dynamic Island growing for AirPods, Apple Pay or a timer.
struct BannerContent: View {
    let notice: NoticeCenter.Notice

    var body: some View {
        HStack(spacing: 12) {
            if let image = notice.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .onDrag { notice.fileURL.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
            } else {
                Image(systemName: notice.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Theme.tint(notice.tint))
                    .symbolEffect(.bounce, value: notice.id)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let detail = notice.detail {
                    Text(detail)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let level = notice.battery {
                BatteryShape(level: level, charging: notice.tint == .mint)
            } else if let progress = notice.progress {
                ProgressRing(progress: progress, tint: Theme.tint(notice.tint), lineWidth: 3.5)
                    .frame(width: 28, height: 28)
            }
        }
    }
}

/// A drawn battery for the charging and low-battery banners: green while charging, red when low.
struct BatteryShape: View {
    let level: Int
    let charging: Bool

    var body: some View {
        let fraction = CGFloat(min(max(level, 0), 100)) / 100
        let fill: Color = charging ? Theme.mint : (level <= 20 ? Theme.red : .white)
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.white.opacity(0.45), lineWidth: 1.5)
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(fill)
                    .frame(width: max(4, 36 * fraction))
                    .padding(3)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: 42, height: 22)
            Capsule().fill(Color.white.opacity(0.45)).frame(width: 2.5, height: 8)
        }
        .animation(.spring(duration: 0.6), value: level)
        .accessibilityLabel("\(level) percent\(charging ? ", charging" : "")")
    }
}

// MARK: - Open

struct ExpandedNotchView: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var media: MediaController
    @ViewState private var showsProfiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if vm.tab == .search {
                SearchHeader(vm: vm, search: vm.services.search, sideWidth: sideWidth, cameraGap: cameraGap)
            } else {
                header
            }
            PanelContent(vm: vm, tab: vm.tab)
                .id(vm.tab)
                .transition(AnyTransition.asymmetric(
                    insertion: AnyTransition(.blurReplace).combined(with: .scale(scale: 0.96, anchor: .top)),
                    removal: AnyTransition(.blurReplace)
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .bottom) {
                    if showsProfiles && vm.tab == .home {
                        ProfileRow { showsProfiles = false }
                            .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                }
        }
        .padding(.horizontal, 18)
        // Clear of the 40 pt bottom corners, so nothing sits on the curve.
        .padding(.bottom, 26)
        .foregroundStyle(.white)
        .animation(NotchViewModel.tabSpring, value: vm.tab)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: showsProfiles)
        .onChange(of: vm.isOpen) { _, open in if !open { showsProfiles = false } }
    }

    private var cameraGap: CGFloat { vm.geometry.hasHardwareNotch ? vm.baseSize.width + 20 : 20 }
    private var sideWidth: CGFloat { max(120, (vm.openSize.width - NotchGeometry.openSideInset * 2 - 36 - cameraGap) / 2) }

    /// The open panel's symbol and name top left, like a window title, with the panel's own chip
    /// beside it (Home's profile, Now Playing's source); the tabs live in the pill under the notch.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: vm.tab.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18)
                Text(vm.tab.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                headerChip
            }
            .frame(width: sideWidth, alignment: .leading)
            .animation(NotchViewModel.tabSpring, value: vm.tab)
            Spacer(minLength: cameraGap)
            HStack(spacing: 6) {
                if vm.tab == .home {
                    IconButton(
                        symbol: vm.isEditingWidgets ? "checkmark" : "slider.horizontal.3",
                        label: vm.isEditingWidgets ? "Done" : "Edit widgets",
                        size: 26,
                        tint: vm.isEditingWidgets ? Theme.mint : .white
                    ) {
                        vm.isPinned = !vm.isEditingWidgets
                        withAnimation(.spring(duration: 0.35, bounce: 0.3)) { vm.isEditingWidgets.toggle() }
                    }
                }
                if PanelWindows.canDetach(vm.tab) {
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Open in a window", size: 26) {
                        PanelWindows.shared.show(vm.tab, vm: vm)
                        vm.close()
                    }
                }
                IconButton(symbol: "magnifyingglass", label: "Search (⌘⇧Space)", size: 26) {
                    vm.openSearch()
                }
                IconButton(
                    symbol: vm.isPinned ? "pin.fill" : "pin",
                    label: vm.isPinned ? "Unpin" : "Keep open",
                    size: 26,
                    tint: vm.isPinned ? Theme.accent : .white
                ) { vm.togglePin() }
                IconButton(symbol: "gearshape.fill", label: "Settings", size: 26) {
                    NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                }
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: max(vm.baseSize.height, 30))
    }

    @ViewBuilder private var headerChip: some View {
        switch vm.tab {
        case .home where !settings.profiles.isEmpty:
            HeaderChip(symbol: ProfileRow.symbol(for: settings.activeProfile ?? ""), text: settings.activeProfile ?? "Profiles", isOn: showsProfiles) {
                showsProfiles.toggle()
            }
        case .media:
            MediaSourceChip()
        default:
            EmptyView()
        }
    }
}

/// A small capsule next to the panel's name, for what that panel is showing.
struct HeaderChip: View {
    let symbol: String
    let text: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isOn ? 90 : 0))
            }
            .foregroundStyle(isOn ? Color.black : .white)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(isOn ? Color.white : Theme.surface))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .animation(.spring(duration: 0.3, bounce: 0.3), value: isOn)
    }
}

/// Profiles in a row: each with how many panels it has. A tap switches to it.
struct ProfileRow: View {
    @EnvironmentObject private var settings: SettingsStore
    let done: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(settings.profiles) { profile in
                let active = settings.activeProfile == profile.name
                Button {
                    withAnimation(NotchViewModel.tabSpring) { settings.apply(profile) }
                    done()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: Self.symbol(for: profile.name)).font(.system(size: 10, weight: .semibold))
                        Text(profile.name).font(.system(size: 11.5, weight: .semibold))
                        Text("\(profile.tabs.count)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(active ? Color.black.opacity(0.55) : Theme.tertiary)
                    }
                    .foregroundStyle(active ? Color.black : .white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(active ? Color.white : Theme.surface))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            Button {
                NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                NotificationCenter.default.post(name: .macislandShowPane, object: SettingsPane.general.rawValue)
                done()
            } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                    .background(Circle().fill(Theme.surface))
            }
            .buttonStyle(PressableStyle())
            .help("Save or edit profiles in Settings › General")
        }
        .padding(.top, 34)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background {
            // The panel blurs and darkens only behind the pills, fading out upwards,
            // like the scrim under a sheet's buttons on iOS.
            let fade = LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.55), .init(color: .black, location: 1)],
                                      startPoint: .top, endPoint: .bottom)
            ZStack {
                VisualEffectBackground(material: .hudWindow, blending: .withinWindow)
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
            .mask(fade)
            .padding(.horizontal, -18)
            .allowsHitTesting(false)
        }
    }

    static func symbol(for name: String) -> String {
        switch name.lowercased() {
        case "everything", "quick": "square.grid.2x2.fill"
        case "work": "briefcase.fill"
        case "personal": "person.fill"
        case "focus": "moon.fill"
        case "plan": "list.clipboard.fill"
        case "simple": "sparkle"
        default: "rectangle.stack.fill"
        }
    }
}

/// Now Playing's source: which player's music shows, with a menu to pin one.
struct MediaSourceChip: View {
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Menu {
            Picker("Source", selection: $settings.mediaSource) {
                ForEach(MediaSourcePreference.allCases) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(.inline)
            Divider()
            if let name = media.nowPlaying?.appName {
                Button("Open \(name)") { media.openSourceApp() }
            }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(media.isPlaying ? Theme.mint : Theme.tertiary).frame(width: 6, height: 6)
                Text(media.nowPlaying?.appName ?? settings.mediaSource.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Theme.surface))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Which view a panel shows, shared by the notch and by a panel opened in its own window.
/// Panels with sections (AI Coding, Focus, Shelf, System, Launcher) show their sections across the top.
struct PanelContent: View {
    @ObservedObject var vm: NotchViewModel
    let tab: NotchTab

    var body: some View {
        if tab.sections.isEmpty {
            single(tab)
        } else {
            SectionedPanel(tab: tab) { section in
                sectioned(section)
            }
        }
    }

    @ViewBuilder private func single(_ tab: NotchTab) -> some View {
        switch tab {
        case .home: HomePanel(vm: vm)
        case .media: MediaPanel()
        case .calendar: CalendarPanel()
        case .shelf: ShelfPanel(vm: vm)
        case .agent: AgentPanel()
        case .timers: TimersPanel()
        case .notes: NotesPanel()
        case .mirror: MirrorPanel()
        case .launch: LaunchPanel()
        case .clipboard: ClipboardPanel()
        case .system: SystemPanel()
        case .toggles: TogglesPanel()
        case .translate: TranslatePanel()
        case .shortcuts: ShortcutsPanel()
        case .prompter: PrompterPanel()
        case .commands: CommandsPanel(vm: vm)
        case .meeting: MeetingPanel(vm: vm)
        case .search: SearchPanel(vm: vm, search: vm.services.search)
        case .coding: CodingPanel()
        case .code: PullRequestsPanel()
        case .health: HealthPanel()
        case .activities: LiveActivitiesPanel(vm: vm)
        }
    }

    @ViewBuilder private func sectioned(_ section: String) -> some View {
        switch (tab, section) {
        case (.coding, "approvals"): AgentPanel()
        case (.coding, "pulls"): PullRequestsPanel()
        case (.coding, _): CodingPanel()
        case (.timers, "health"): HealthPanel()
        case (.timers, _): TimersPanel()
        case (.shelf, "clipboard"): ClipboardPanel()
        case (.shelf, _): ShelfPanel(vm: vm)
        case (.system, "toggles"): TogglesPanel()
        case (.system, _): SystemPanel()
        case (.launch, "shortcuts"): ShortcutsPanel()
        case (.launch, "commands"): CommandsPanel(vm: vm)
        case (.launch, "links"): LaunchPanel(fixedMode: 2)
        case (.launch, _): LaunchPanel(fixedMode: 0)
        default: single(tab)
        }
    }
}

/// A panel's sections as small capsules across the top, remembered per panel.
struct SectionedPanel<Content: View>: View {
    let tab: NotchTab
    @ViewBuilder var content: (String) -> Content
    @AppStorage private var section: String
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var pulls: PullRequests
    @EnvironmentObject private var shelf: ShelfStore

    init(tab: NotchTab, @ViewBuilder content: @escaping (String) -> Content) {
        self.tab = tab
        self.content = content
        _section = AppStorage(wrappedValue: tab.sections.first?.id ?? "", "section." + tab.rawValue)
    }

    var body: some View {
        let current = tab.sections.contains { $0.id == section } ? section : (tab.sections.first?.id ?? "")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(tab.sections, id: \.id) { item in
                    FilterChip(title: item.title, symbol: item.symbol, count: count(item.id), isOn: current == item.id) {
                        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { section = item.id }
                    }
                }
                Spacer(minLength: 0)
            }
            content(current)
                .id(current)
                .transition(.blurReplace)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// A count where it helps: requests waiting, pull requests to review, files on the shelf.
    private func count(_ id: String) -> Int? {
        switch id {
        case "approvals": agents.queue.isEmpty ? nil : agents.queue.count
        case "pulls": pulls.toReview.isEmpty ? nil : pulls.toReview.count
        case "files": shelf.items.isEmpty ? nil : shelf.items.count
        default: nil
        }
    }
}

struct TabDock: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var shelf: ShelfStore
    @EnvironmentObject private var notes: NotesStore

    var body: some View {
        let glass = settings.style == .glass
        HStack(spacing: NotchGeometry.dockSpacing) {
            ForEach(settings.tabs) { tab in
                TabButton(tab: tab, isSelected: vm.tab == tab, badge: badge(for: tab)) {
                    withAnimation(NotchViewModel.tabSpring) { vm.tab = tab }
                }
            }
        }
        .padding(.horizontal, NotchGeometry.dockPadding)
        .frame(height: NotchGeometry.dockHeight)
        .background {
            // Blurred like the Dock and Control Center: the desktop shows softly through it.
            if glass {
                Color.black.opacity(0.12).notchGlass(in: Capsule())
            } else {
                ZStack {
                    VisualEffectBackground(material: .hudWindow)
                    Color.black.opacity(0.28)
                }
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
        .background(
            Capsule()
                .fill(Color.black.opacity(0.01))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        )
        .contentShape(Capsule())
        .environment(\.colorScheme, .dark)
    }

    private func badge(for tab: NotchTab) -> Int {
        switch tab {
        case .agent, .coding: agents.queue.count
        case .shelf: shelf.items.count
        case .notes: notes.openTodoCount
        default: 0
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
                            .fill(tab == .agent || tab == .coding ? Theme.mint : Theme.accent)
                            .frame(width: 7, height: 7)
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .help(tab.title)
        .accessibilityLabel(badge > 0 ? "\(tab.title), \(badge)" : tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct BatteryGlyph: View {
    let battery: SystemMonitor.Battery

    var body: some View {
        HStack(spacing: 4) {
            Text("\(battery.level)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(Theme.secondary, lineWidth: 1)
                    .frame(width: 22, height: 11)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(fill)
                    .frame(width: max(2, 18 * CGFloat(battery.level) / 100), height: 7)
                    .padding(.leading, 2)
                if battery.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22)
                }
            }
            RoundedRectangle(cornerRadius: 1).fill(Theme.secondary).frame(width: 1.5, height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(battery.level) percent\(battery.isCharging ? ", charging" : "")")
    }

    private var fill: Color {
        if battery.isCharging || battery.isPluggedIn { return Theme.mint }
        if battery.level <= 20 { return Theme.red }
        return .white
    }
}


/// The right-hand side of another app's live activity: a call clock, a countdown, a progress ring or a label.
struct AppActivityTrailing: View {
    let activity: AppActivity
    let now: Date

    var body: some View {
        if let started = activity.startedAt {
            HStack(spacing: 4) {
                Image(systemName: activity.symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.tint(activity.tint))
                Text(formatClock(max(0, now.timeIntervalSince(started))))
                    .monospacedDigit()
                    .foregroundStyle(Theme.tint(activity.tint))
                    .contentTransition(.numericText())
            }
        } else if let ends = activity.endsAt {
            Text(formatClock(max(0, ends.timeIntervalSince(now))))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        } else if let progress = activity.progress {
            ProgressRing(progress: progress, tint: Theme.tint(activity.tint))
                .frame(width: 16, height: 16)
        } else if let trailing = activity.trailing {
            Text(trailing)
                .lineLimit(1)
                .foregroundStyle(Theme.tint(activity.tint))
        } else {
            Image(systemName: activity.symbol).foregroundStyle(Theme.tint(activity.tint))
        }
    }
}


/// Volume and brightness in the closed notch, like the Dynamic Island's: a slim track that fills
/// smoothly, with the level's percentage beside it, and a dimmed track when muted.
struct HUDBar: View {
    let level: Double
    let kind: SystemMonitor.HUDKind

    var body: some View {
        HStack(spacing: 7) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(level > 0 ? 5 : 0, proxy.size.width * level))
                        .shadow(color: .white.opacity(0.35), radius: 3)
                }
            }
            .frame(width: 58, height: 5)
            Text("\(Int((level * 100).rounded()))")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 22, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .animation(.spring(duration: 0.22, bounce: 0.05), value: level)
        .accessibilityHidden(true)
    }
}


/// One line that scrolls slowly when it's wider than its space, like the Dynamic Island's song names.
struct MarqueeText: View {
    let text: String
    @ViewState private var textWidth: CGFloat = 0
    @ViewState private var boxWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let overflow = textWidth - proxy.size.width
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: overflow <= 0 || reduceMotion)) { context in
                let offset = overflow > 0 && !reduceMotion ? marqueeOffset(context.date, travel: overflow + 24) : 0
                HStack(spacing: 24) {
                    label
                    if overflow > 0 && !reduceMotion { label }
                }
                .offset(x: -offset)
                .frame(maxWidth: .infinity, alignment: overflow > 0 ? .leading : .center)
            }
            .onAppear { boxWidth = proxy.size.width }
        }
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }

    private var label: some View {
        Text(text)
            .lineLimit(1)
            .fixedSize()
            .background(GeometryReader { inner in Color.clear.onAppear { textWidth = inner.size.width }.onChange(of: text) { _, _ in textWidth = inner.size.width } })
    }

    /// Waits a moment, scrolls at 30 points a second, then starts over.
    private func marqueeOffset(_ date: Date, travel: CGFloat) -> CGFloat {
        let speed: CGFloat = 30, pause: Double = 1.5
        let cycle = Double(travel / speed) + pause
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : CGFloat(t - pause) * speed
    }
}

/// The AirDrop request under the camera: who is sending, what it is, and Decline or Accept.
/// The buttons press the system alert's own buttons, so macOS still does the transfer.
struct AirDropCard: View {
    let request: AirDropRequests.Request
    @EnvironmentObject private var airDrop: AirDropRequests

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AirDrop")
                        .font(.system(size: 15, weight: .bold))
                    Text("From \(request.sender)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Image(nsImage: request.fileIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 46, height: 52)
                    .offset(y: -12)
                    .help(request.summary)
            }
            .frame(height: 40)
            HStack(spacing: 10) {
                Button { airDrop.decline() } label: {
                    Text("Decline")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                Button { airDrop.accept() } label: {
                    Text("Accept")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Capsule().fill(Color(red: 0.0, green: 0.36, blue: 0.85)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
    }
}

/// The device turning in place, like the AirPods when you open the case near an iPhone.
struct SpinningDeviceGlyph: View {
    let symbol: String
    @ViewState private var start = Date()

    var body: some View {
        if let kind = AirPodsModel.kind(for: symbol) {
            // AirPods turn in real 3D, like the iPhone's Dynamic Island.
            // Nearly the notch's full height, as on the iPhone.
            AirPods3DView(kind: kind)
                .frame(width: 34, height: 34)
                .offset(y: 1)
                .frame(width: 28, height: 26)
        } else {
            flatTurn
        }
    }

    private var flatTurn: some View {
        // Driven by the clock rather than a repeating animation, which would also loop the
        // glyph's position while the notch grows around it.
        TimelineView(.animation) { context in
            // A turn about the vertical axis: the width follows the cosine of the angle, and the
            // glyph mirrors as its back comes round. Plain 2D, so it draws the same everywhere.
            let phase = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 2.6) / 2.6
            let turn = cos(phase * 2 * .pi)
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color(white: 0.72 + 0.28 * abs(turn)))
                .scaleEffect(x: abs(turn) < 0.06 ? (turn < 0 ? -0.06 : 0.06) : turn, y: 1)
        }
        .frame(width: 22, height: 22)
    }
}

/// The battery ring on the right: it fills to the level once the device reports it, green, red
/// when low; until then it turns while the level is looked up.
struct DeviceBatteryRing: View {
    let connection: DeviceConnections.Connection
    @ViewState private var shown: Double = 0

    var body: some View {
        ZStack {
            if let level = connection.battery {
                let tint: Color = level <= 20 ? Color(red: 1, green: 0.27, blue: 0.23) : Color(red: 0.2, green: 0.84, blue: 0.29)
                ProgressRing(progress: shown, tint: tint, lineWidth: 2.6)
                    .onAppear { fill(to: level) }
                    .onChange(of: level) { _, value in fill(to: value) }
                    .help("\(level)%")
            } else if connection.batteryChecked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color(red: 0.2, green: 0.84, blue: 0.29))
                    .transition(.scale.combined(with: .opacity))
            } else {
                TimelineView(.animation) { context in
                    Circle()
                        .trim(from: 0, to: 0.22)
                        .stroke(Color(red: 0.2, green: 0.84, blue: 0.29), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360))
                }
            }
        }
        .frame(width: 20, height: 20)
        .frame(width: 22, height: 22)
        .animation(.spring(duration: 0.4, bounce: 0.3), value: connection.batteryChecked)
    }

    private func fill(to level: Int) {
        withAnimation(.spring(duration: 0.9, bounce: 0.15)) { shown = Double(level) / 100 }
    }
}

/// Apple's own battery symbol (SF Symbols), at the level's step and coloured like the iPhone's:
/// red at 20% or below, green while charging above that, white otherwise.
struct PowerBattery: View {
    static let width: CGFloat = 27
    let level: Int
    let charging: Bool

    static func tint(level: Int, charging: Bool) -> Color {
        if level <= 20 { return Color(red: 1, green: 0.27, blue: 0.23) }
        return charging ? Color(red: 0.2, green: 0.84, blue: 0.29) : .white
    }

    static func symbol(for level: Int) -> String {
        switch level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    var body: some View {
        Image(systemName: Self.symbol(for: level))
            .font(.system(size: 15, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Self.tint(level: level, charging: charging))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: Self.width)
            .accessibilityLabel("\(level) percent\(charging ? ", charging" : "")")
    }
}

/// The copilot's suggested answer under the camera: the question, small, then what to say.
struct CopilotAnswerCard: View {
    let card: MeetingCopilot.Card
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(card.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 6)
                Button { meeting.copy(card) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.plain)
                    .help("Copy")
                Button { meeting.dismissNotchCard() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help("Dismiss")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.secondary)
            Text(card.text.isEmpty ? "Thinking…" : card.text)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.interpolate)
                .animation(.easeOut(duration: 0.15), value: card.text)
        }
    }
}

/// A red recording dot that breathes, for the copilot while it listens.
struct RecordingDot: View {
    var body: some View {
        TimelineView(.animation) { context in
            let phase = (sin(context.date.timeIntervalSinceReferenceDate * 2.4) + 1) / 2
            Circle()
                .fill(Color(red: 1, green: 0.27, blue: 0.23))
                .frame(width: 9, height: 9)
                .opacity(0.55 + 0.45 * phase)
        }
        .frame(width: 20, height: 20)
    }
}
