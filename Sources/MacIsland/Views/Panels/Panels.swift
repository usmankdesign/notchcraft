import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Home

/// A row of widgets, like the iPhone's Today view: music, next event, timer and status.
struct HomePanel: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var shelf: ShelfStore
    @EnvironmentObject private var notes: NotesStore
    @EnvironmentObject private var agents: AgentServer

    @EnvironmentObject private var activities: ActivityCenter
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        VStack(spacing: 8) {
            if vm.isEditingWidgets {
                WidgetEditor(vm: vm)
            } else {
                LiveNowStrip()
                cards.environment(\.cardsAreBare, true)
                    .contextMenu {
                        Button("Edit Widgets") { vm.isPinned = true; withAnimation(.spring(duration: 0.35)) { vm.isEditingWidgets = true } }
                    }
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: activities.activities.map(\.id))
    }

    /// Widgets get fixed widths in proportion to their weight. Ones that would fall below
    /// their minimum are left off instead of being squeezed until their text wraps.
    private var cards: some View {
        GeometryReader { proxy in
            let layout = HomeWidget.layout(settings.homeWidgets, width: proxy.size.width)
            HStack(spacing: 0) {
                ForEach(Array(layout.enumerated()), id: \.element.widget) { index, slot in
                    if index > 0 {
                        if settings.widgetDividers { WidgetDivider().padding(.horizontal, HomeWidget.gap / 2 - 0.5) }
                        else { Color.clear.frame(width: HomeWidget.gap) }
                    }
                    widget(slot.widget)
                        .frame(width: slot.width)
                        .clipped()
                }
                if settings.homeWidgets.isEmpty {
                    widgetEmpty(symbol: "square.grid.2x2", title: "Pick your widgets in Settings › Widgets", action: "Choose") {
                        NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                        NotificationCenter.default.post(name: .macislandShowPane, object: SettingsPane.panels.rawValue)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
    }

    @ViewBuilder private func widget(_ item: HomeWidget) -> some View {
        switch item {
        case .media:
            HomeMediaWidget()
        case .calendar:
            CalendarWeekWidget()
        case .weather:
            WeatherCard()
        case .focus:
            FocusDialWidget()
        case .reminders:
            RemindersWidget()
        case .glance:
            VStack(spacing: 8) {
                statusTile(symbol: "tray.full.fill", value: "\(shelf.items.count)", label: "On shelf") { vm.tab = .shelf }
                statusTile(symbol: "checklist", value: "\(notes.openTodoCount)", label: "To-dos") { vm.tab = .notes }
                statusTile(symbol: "terminal.fill", value: "\(agents.queue.count)", label: "Waiting") { vm.tab = .agent }
            }
            .frame(width: 112)
        case .system:
            SystemMiniCard()
        case .shortcuts:
            ShortcutsCard()
        case .toggles:
            TogglesMiniCard()
        case .aiUsage:
            AIUsageWidget()
        case .lyrics:
            LyricsWidget()
        }
    }

    private func widgetEmpty(symbol: String, title: String, action: String?, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
            Spacer(minLength: 0)
            if let action {
                Button(action, action: perform).buttonStyle(PillButtonStyle())
            }
        }
    }

    private func statusTile(symbol: String, value: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 16)
                Text(value).font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                Text(label).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private func eventLabel(_ event: UpcomingEvent) -> String {
        let now = calendar.now
        if event.start <= now { return "NOW" }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "IN \(minutes) MIN" }
        return event.start.formatted(date: .omitted, time: .shortened).uppercased()
    }
}

// MARK: - Now playing

struct MediaPanel: View {
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        if let track = media.nowPlaying {
            HStack(spacing: 18) {
                ArtworkView(image: media.artwork ?? media.appIcon(), size: 104, radius: 20)
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 6)
                    .overlay(alignment: .bottomTrailing) {
                        if let icon = media.appIcon() {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 28, height: 28)
                                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                                .offset(x: 6, y: 6)
                        }
                    }
                    .onTapGesture { media.openSourceApp() }
                    .help("Open \(track.appName)")
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — "))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    LyricLine()
                    Spacer(minLength: 6)
                    ProgressScrubber(duration: track.duration)
                    HStack(spacing: 10) {
                        Text(media.needsAutomationPermission
                             ? "Allow control of \(track.appName) in Privacy › Automation"
                             : track.appName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(media.needsAutomationPermission ? Theme.accent : Theme.tertiary)
                            .lineLimit(1)
                        Spacer()
                        IconButton(symbol: "backward.fill", label: "Previous track", size: 34) { media.previous() }
                        IconButton(
                            symbol: track.isPlaying ? "pause.fill" : "play.fill",
                            label: track.isPlaying ? "Pause" : "Play",
                            size: 40,
                            filled: true
                        ) { media.playPause() }
                        IconButton(symbol: "forward.fill", label: "Next track", size: 34) { media.next() }
                        OutputPicker()
                    }
                }
            }
            .background(alignment: .leading) {
                // A soft glow in the artwork's colour, behind the cover.
                if settings.artworkGlow {
                    RadialGradient(colors: [media.artworkTint.opacity(0.32), .clear], center: .init(x: 0.12, y: 0.5), startRadius: 10, endRadius: 260)
                        .blur(radius: 24)
                        .padding(-40)
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 0.6), value: media.artworkTint)
                }
            }
        } else {
            EmptyStateView(symbol: "music.note", title: "Nothing playing", message: "Play something in any app: Music, Spotify, Safari, Chrome, Podcasts, VLC and more.") {
                HStack(spacing: 8) {
                    if media.isInstalled("com.spotify.client") {
                        Button("Spotify") { media.openPlayer("com.spotify.client") }.buttonStyle(PillButtonStyle())
                    }
                    Button("Music") { media.openPlayer("com.apple.Music") }.buttonStyle(PillButtonStyle())
                }
            }
        }
    }
}

struct ProgressScrubber: View {
    let duration: Double
    @EnvironmentObject private var media: MediaController
    @ViewState private var dragFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = media.position(at: context.date)
            let fraction = dragFraction ?? (duration > 0 ? position / duration : 0)
            VStack(spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surfaceStrong)
                        Capsule().fill(Color.white).frame(width: max(6, proxy.size.width * fraction))
                    }
                    .frame(height: dragFraction == nil ? 6 : 9)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                withAnimation(.spring(duration: 0.2)) {
                                    dragFraction = min(1, max(0, value.location.x / proxy.size.width))
                                }
                            }
                            .onEnded { value in
                                media.seek(to: duration * min(1, max(0, value.location.x / proxy.size.width)))
                                withAnimation(.spring(duration: 0.25)) { dragFraction = nil }
                            }
                    )
                }
                .frame(height: 12)
                HStack {
                    Text(formatClock(duration * fraction))
                    Spacer()
                    Text("-" + formatClock(max(0, duration - duration * fraction)))
                }
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.tertiary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(formatClock(media.position()))
    }
}

// MARK: - Up next

struct CalendarPanel: View {
    @EnvironmentObject private var calendar: CalendarService

    var body: some View {
        if calendar.hasAccess {
            HStack(alignment: .top, spacing: 24) {
                AgendaColumn()
                MonthGrid()
                    .frame(width: 250)
            }
        } else if calendar.status == .notDetermined {
            EmptyStateView(symbol: "calendar", title: "See your next meeting here", message: "MacIsland reads the calendars on this Mac. Nothing leaves it.") {
                Button("Allow Access") { calendar.requestAccess() }.buttonStyle(PillButtonStyle(kind: .accent))
            }
        } else {
            EmptyStateView(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off", message: "Turn on full access for MacIsland in Privacy & Security › Calendars.") {
                Button("Open Settings") { calendar.openPrivacySettings() }.buttonStyle(PillButtonStyle())
            }
        }
    }
}

struct EventCard: View {
    let event: UpcomingEvent
    let now: Date

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(relativeLabel)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                Text(event.title)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(2)
                Text(detailLine)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let url = event.meetingURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("Join \(event.provider ?? "Call")", systemImage: "video.fill")
                    }
                    .buttonStyle(PillButtonStyle(kind: .accent))
                }
            }
        }
    }

    private var relativeLabel: String {
        let time = event.start.formatted(date: .omitted, time: .shortened)
        if event.start <= now {
            return "NOW · UNTIL \(event.end.formatted(date: .omitted, time: .shortened))"
        }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "IN \(minutes) MIN · \(time)" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "IN \(hours) H · \(time)" : "IN \(hours) H \(rest) MIN · \(time)"
    }

    private var detailLine: String {
        let range = "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
        guard let location = event.location, !location.isEmpty, event.meetingURL == nil else { return range }
        return "\(range) · \(location)"
    }
}

// MARK: - Shelf

struct ShelfPanel: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var shelf: ShelfStore

    var body: some View {
        if vm.isFileDragging || vm.isDropTargeted {
            DropTargets()
        } else if shelf.items.isEmpty {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundStyle(Theme.tertiary)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Theme.accent)
                        Text("Drop files on the notch to park them here")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Drag them out into any app. Right-click a file to convert, zip or AirDrop it.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(shelf.items.count == 1 ? "1 file" : "\(shelf.items.count) files")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    if shelf.hasImages {
                        IconButton(symbol: "doc.richtext", label: "Combine images into a PDF", size: 26) { shelf.combineImagesToPDF() }
                    }
                    IconButton(symbol: "archivebox", label: "Compress all into a ZIP", size: 26) { shelf.zip(urls: shelf.urls) }
                    IconButton(symbol: "eye", label: "Quick Look all", size: 26) { shelf.quickLook(shelf.items) }
                    IconButton(symbol: "dot.radiowaves.up.forward", label: "AirDrop all", size: 26) { shelf.airDrop(shelf.items) }
                    IconButton(symbol: "trash", label: "Clear unpinned files", size: 26) { shelf.clear() }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items.reversed()) { item in
                            ShelfTile(item: item)
                        }
                    }
                }
            }
        }
    }
}

/// Shown while a file is being dragged: drop it on the action you want.
struct DropTargets: View {
    @EnvironmentObject private var shelf: ShelfStore

    var body: some View {
        HStack(spacing: 10) {
            DropTarget(symbol: "tray.and.arrow.down.fill", title: "Shelf", subtitle: "Keep it here") { urls in
                shelf.add(urls)
            }
            DropTarget(symbol: "dot.radiowaves.up.forward", title: "AirDrop", subtitle: "Send it nearby") { urls in
                shelf.airDrop(urls: urls)
            }
            DropTarget(symbol: "archivebox.fill", title: "Compress", subtitle: "Make a ZIP") { urls in
                shelf.zip(urls: urls)
            }
        }
    }
}

struct DropTarget: View {
    let symbol: String
    let title: String
    let subtitle: String
    let perform: ([URL]) -> Void
    @ViewState private var isTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(isTargeted ? Color.black : Theme.accent)
                .symbolEffect(.bounce, value: isTargeted)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(subtitle).font(.system(size: 11)).foregroundStyle(isTargeted ? Color.black.opacity(0.7) : Theme.secondary)
        }
        .foregroundStyle(isTargeted ? Color.black : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(isTargeted ? Theme.accent : Theme.card))
        .scaleEffect(isTargeted ? 1.03 : 1)
        .animation(.spring(duration: 0.25, bounce: 0.3), value: isTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
            ShelfStore.loadURLs(from: providers) { urls in
                MainActor.assumeIsolated { perform(urls) }
            }
            return true
        }
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    @EnvironmentObject private var shelf: ShelfStore
    @ViewState private var isHovering = false

    var body: some View {
        let url = shelf.url(for: item)
        VStack(spacing: 6) {
            ZStack {
                Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .data))
                    .resizable()
                    .frame(width: 48, height: 48)
                if shelf.busyItemIDs.contains(item.id) {
                    ProgressView().controlSize(.small)
                }
            }
            Text(item.name)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 86)
        }
        .padding(8)
        .frame(width: 104, height: 108)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(isHovering ? Theme.surfaceStrong : Theme.card))
        .overlay(alignment: .topLeading) {
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .padding(7)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovering {
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                .padding(5)
                .accessibilityLabel("Remove \(item.name)")
            }
        }
        .scaleEffect(isHovering ? 1.03 : 1)
        .animation(.spring(duration: 0.25, bounce: 0.3), value: isHovering)
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) { shelf.open(item) }
        .onDrag { url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { shelf.open(item) }
            Button("Quick Look") { shelf.quickLook([item]) }
            Button("Show in Finder") { shelf.reveal(item) }
            Button("AirDrop") { shelf.airDrop([item]) }
            Button("Copy") { shelf.copy([item]) }
            Button(item.isPinned ? "Unpin" : "Pin to Shelf") { shelf.togglePin(item) }
            Menu("Convert") {
                ForEach(shelf.targets(for: item)) { target in
                    Button {
                        shelf.convert(item, to: target)
                    } label: {
                        Label(target.title, systemImage: target.symbol)
                    }
                }
            }
            Divider()
            Button("Remove from Shelf", role: .destructive) { shelf.remove(item) }
        }
        .help(url.map { abbreviatePath($0.path) } ?? item.name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.name)
        .accessibilityHint("Double-click to open, drag to move it into another app, right-click for more")
    }
}

// MARK: - Agents

struct AgentPanel: View {
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var section = 0

    var body: some View {
        if agents.queue.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SegmentedPills(options: ["Activity", "Limits"], selection: $section)
                    Spacer()
                    if section == 1 { AIUsageUpdatedButton() }
                }
                if section == 0 { requests } else { AILimitsView() }
            }
        } else {
            requests
        }
    }

    @ViewBuilder private var requests: some View {
        if let request = agents.queue.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Theme.mint).frame(width: 6, height: 6)
                    Text(request.source.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.mint)
                    if let cwd = request.cwd {
                        Text("· \(abbreviatePath(cwd))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if agents.queue.count > 1 {
                        Text("+\(agents.queue.count - 1) waiting")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                Text(request.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                ScrollView {
                    Text(request.detail.isEmpty ? "No details sent." : request.detail)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 60)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                HStack(spacing: 8) {
                    Text("⌘↩ allow · ⌘⌫ deny")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                    Spacer()
                    Button("Deny") { agents.denyCurrent() }
                        .keyboardShortcut(.delete, modifiers: .command)
                        .buttonStyle(PillButtonStyle())
                    Button("Allow") { agents.allowCurrent() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(PillButtonStyle(kind: .mint))
                }
            }
        } else if settings.agentServerEnabled && !agents.isListening {
            EmptyStateView(
                symbol: "exclamationmark.triangle.fill",
                title: "The approval server isn't running",
                message: agents.lastError ?? "Check the port in Settings › Agents."
            ) {
                Button("Retry") { agents.start(port: settings.agentPort) }.buttonStyle(PillButtonStyle())
            }
        } else if !settings.agentServerEnabled {
            EmptyStateView(symbol: "terminal.fill", title: "Agent approvals are off", message: "Turn them on to approve Claude Code and script requests from the notch.") {
                Button("Turn On") { settings.agentServerEnabled = true }.buttonStyle(PillButtonStyle(kind: .mint))
            }
        } else if agents.history.isEmpty {
            EmptyStateView(symbol: "terminal.fill", title: "No agent is waiting", message: "Connect Claude Code, Codex or any script in Settings › Agents.") {
                Button("Set Up") { NotificationCenter.default.post(name: .macislandOpenSettings, object: nil) }.buttonStyle(PillButtonStyle())
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("No agent is waiting. Recent decisions:")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                ForEach(agents.history.prefix(3)) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.decision == .allow ? "checkmark.circle.fill" : (entry.decision == .deny ? "xmark.circle.fill" : "clock.fill"))
                            .foregroundStyle(entry.decision == .allow ? Theme.mint : (entry.decision == .deny ? Theme.red : Theme.tertiary))
                        Text(entry.request.title).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Text(entry.decidedAt.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                }
            }
        }
    }
}

// MARK: - Timers

struct TimersPanel: View {
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var timers: QuickTimers
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        HStack(spacing: 12) {
            Card(padding: 14) {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(Theme.surfaceStrong, lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: focus.progress)
                            .stroke(focus.phase == .focus ? Theme.mint : Theme.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: focus.progress)
                        VStack(spacing: 0) {
                            Text(formatClock(focus.remaining))
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText(countsDown: true))
                            Text(focus.phase.title.uppercased())
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .frame(width: 104, height: 104)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(focus.phase.title), \(formatClock(focus.remaining)) left")

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pomodoro").font(.system(size: 15, weight: .semibold))
                        Text(sessionsText).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        Spacer(minLength: 2)
                        HStack(spacing: 6) {
                            Button(focus.isRunning ? "Pause" : (focus.isPaused ? "Resume" : "Start")) { focus.toggle() }
                                .buttonStyle(PillButtonStyle(kind: .mint))
                            IconButton(symbol: "forward.end.fill", label: "Skip to next phase", size: 30) { focus.skip() }
                            IconButton(symbol: "arrow.counterclockwise", label: "Reset", size: 30) { focus.reset() }
                        }
                        if !focus.isActive && focus.phase == .focus {
                            HStack(spacing: 6) {
                                IconButton(symbol: "minus", label: "Five minutes shorter", size: 24) { focus.adjust(byMinutes: -5) }
                                Text("\(settings.focusMinutes) min")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                IconButton(symbol: "plus", label: "Five minutes longer", size: 24) { focus.adjust(byMinutes: 5) }
                            }
                        }
                    }
                }
            }

            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(QuickTimers.presets, id: \.self) { minutes in
                                Button(minutes >= 60 ? "\(minutes / 60)h" : "\(minutes)m") { timers.add(minutes: minutes) }
                                    .buttonStyle(PillButtonStyle())
                            }
                        }
                    }
                    if timers.timers.isEmpty {
                        Text("Tap a time to start a timer. They run side by side and show in the closed notch.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    } else {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(timers.timers) { countdown in
                                    HStack(spacing: 8) {
                                        Text(formatClock(countdown.remaining(at: timers.tick)))
                                            .font(.system(size: 17, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(countdown.isRunning ? Theme.accent : Theme.secondary)
                                            .contentTransition(.numericText(countsDown: true))
                                        Text(countdown.label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                        Spacer()
                                        IconButton(symbol: countdown.isRunning ? "pause.fill" : "play.fill", label: countdown.isRunning ? "Pause" : "Resume", size: 26) { timers.toggle(countdown) }
                                        IconButton(symbol: "xmark", label: "Cancel timer", size: 26) { timers.cancel(countdown) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var sessionsText: String {
        let count = focus.sessionsToday
        let base = count == 0 ? "No sessions yet today" : (count == 1 ? "1 session today" : "\(count) sessions today")
        if focus.finishedRecently && focus.phase != .focus { return "Nice work. \(focus.phase.title) next." }
        return base
    }
}

// MARK: - Notes and to-dos

struct NotesPanel: View {
    @EnvironmentObject private var notes: NotesStore
    @ViewState private var mode = 0
    @ViewState private var newTodo = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SegmentedPicker(options: [(0, "Notes"), (1, "To-dos")], selection: $mode)
                Spacer()
                if mode == 0 {
                    IconButton(symbol: "square.and.pencil", label: "New note", size: 26) { notes.newNote() }
                } else if notes.todos.contains(where: \.isDone) {
                    Button("Clear done") { notes.clearDone() }.buttonStyle(PillButtonStyle())
                }
            }
            if mode == 0 { notesView } else { todosView }
        }
    }

    private var notesView: some View {
        HStack(spacing: 10) {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(notes.notes) { note in
                        Button {
                            notes.selectedNoteID = note.id
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(note.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(note.updatedAt.formatted(date: .abbreviated, time: .omitted))
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(notes.selectedNote?.id == note.id ? Theme.surfaceStrong : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete Note", role: .destructive) { notes.delete(note.id) }
                        }
                    }
                }
            }
            .frame(width: 150)

            if let note = notes.selectedNote {
                TextEditor(text: Binding(
                    get: { note.text },
                    set: { notes.update(note.id, text: $0) }
                ))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            } else {
                Button {
                    notes.newNote()
                } label: {
                    Label("Write a note", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var todosView: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent)
                TextField("Add a to-do and press Return", text: $newTodo)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit {
                        notes.addTodo(newTodo)
                        newTodo = ""
                    }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(notes.todos) { item in
                        HStack(spacing: 10) {
                            Button {
                                withAnimation(.spring(duration: 0.3, bounce: 0.3)) { notes.toggle(item) }
                            } label: {
                                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(item.isDone ? Theme.mint : Theme.secondary)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.isDone ? "Mark \(item.title) as not done" : "Mark \(item.title) as done")
                            Text(item.title)
                                .font(.system(size: 13))
                                .strikethrough(item.isDone, color: Theme.tertiary)
                                .foregroundStyle(item.isDone ? Theme.tertiary : .white)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .contextMenu {
                            Button("Delete", role: .destructive) { notes.remove(item) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Mirror

@MainActor
final class MirrorModel: ObservableObject {
    enum Status { case starting, running, unavailable }
    @Published var status: Status = .starting
}

struct MirrorPanel: View {
    @EnvironmentObject private var settings: SettingsStore
    @StateObject private var model = MirrorModel()
    private var camera: CameraController { AppCamera.shared }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card)
                switch model.status {
                case .running:
                    CameraPreview(controller: camera)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                case .starting:
                    ProgressView().controlSize(.small)
                case .unavailable:
                    VStack(spacing: 6) {
                        Image(systemName: "video.slash.fill").font(.system(size: 22)).foregroundStyle(Theme.accent)
                        Text("Camera access is off").font(.system(size: 12, weight: .semibold))
                    }
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)

            VStack(alignment: .leading, spacing: 6) {
                Text("Mirror").font(.system(size: 15, weight: .semibold))
                Text("Check how you look before a call. The camera turns off as soon as you leave this panel.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if model.status == .unavailable {
                    Button("Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
            .frame(width: 190, alignment: .leading)
        }
        .onAppear {
            let model = self.model
            camera.start { ok in
                Task { @MainActor in model.status = ok ? .running : .unavailable }
            }
        }
        .onDisappear { camera.stop() }
    }
}

/// One camera session for the whole app.
enum AppCamera {
    static let shared = CameraController()
}

// MARK: - Launcher

struct LaunchPanel: View {
    @EnvironmentObject private var launch: LaunchStore
    @ViewState private var mode = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SegmentedPicker(options: [(0, "Apps"), (1, "Shortcuts"), (2, "Links")], selection: $mode)
                Spacer()
                IconButton(symbol: "slider.horizontal.3", label: "Edit in Settings", size: 26) {
                    NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                }
            }
            switch mode {
            case 0: appsView
            case 1: shortcutsView
            default: linksView
            }
        }
    }

    private var appsView: some View {
        Group {
            if launch.apps.isEmpty {
                EmptyStateView(symbol: "square.stack.3d.up.fill", title: "No apps pinned", message: "Pin apps in Settings › Launcher to open them from the notch.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(launch.apps) { app in
                            Button { launch.open(app) } label: {
                                VStack(spacing: 6) {
                                    Image(nsImage: launch.icon(for: app)).resizable().frame(width: 52, height: 52)
                                    Text(app.name).font(.system(size: 11)).lineLimit(1).frame(width: 70)
                                }
                            }
                            .buttonStyle(PressableStyle())
                            .help(app.name)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var shortcutsView: some View {
        let names = launch.pinnedShortcuts.isEmpty ? Array(launch.availableShortcuts.prefix(12)) : launch.pinnedShortcuts
        return Group {
            if names.isEmpty {
                EmptyStateView(
                    symbol: "square.stack.3d.up.fill",
                    title: launch.isLoadingShortcuts ? "Loading Shortcuts…" : "No Shortcuts yet",
                    message: "Make Shortcuts in the Shortcuts app and run them from here."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                        ForEach(names, id: \.self) { name in
                            Button { launch.run(shortcut: name) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                                    Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
        }
    }

    private var linksView: some View {
        Group {
            if launch.links.isEmpty {
                EmptyStateView(symbol: "link", title: "No links yet", message: "Add websites you open all the time in Settings › Launcher.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                        ForEach(launch.links) { link in
                            Button { launch.open(link) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "globe").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.blue)
                                    Text(link.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .help(link.url)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Clipboard

struct ClipboardPanel: View {
    @EnvironmentObject private var clipboard: ClipboardHistory
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var copiedID: UUID?

    var body: some View {
        if !settings.clipboardEnabled {
            EmptyStateView(symbol: "doc.on.clipboard.fill", title: "Clipboard history is off", message: "When it's on, MacIsland keeps the last 50 bits of text you copied, in memory only.") {
                Button("Turn On") { settings.clipboardEnabled = true }.buttonStyle(PillButtonStyle(kind: .accent))
            }
        } else if clipboard.entries.isEmpty {
            EmptyStateView(symbol: "doc.on.clipboard.fill", title: "Copy some text", message: "It shows up here. Passwords from password managers are skipped.")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                        TextField("Search", text: $clipboard.query)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Theme.card))
                    IconButton(symbol: "trash", label: "Clear unpinned history", size: 26) { clipboard.clear() }
                }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(clipboard.filtered) { entry in
                            HStack(spacing: 10) {
                                Button {
                                    clipboard.copy(entry)
                                    copiedID = entry.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " "))
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer(minLength: 8)
                                        Text(copiedID == entry.id ? "Copied" : (entry.appName ?? ""))
                                            .font(.system(size: 11))
                                            .foregroundStyle(copiedID == entry.id ? Theme.mint : Theme.tertiary)
                                            .lineLimit(1)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button { clipboard.togglePin(entry) } label: {
                                    Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                                        .font(.system(size: 11))
                                        .foregroundStyle(entry.isPinned ? Theme.accent : Theme.tertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(entry.isPinned ? "Unpin" : "Pin")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                        }
                    }
                }
            }
        }
    }
}


/// Two or three choices in a capsule, like iOS's segmented control in the notch's dark style.
struct SegmentedPills: View {
    let options: [String]
    @Binding var selection: Int
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, title in
                Button { withAnimation(.spring(duration: 0.3, bounce: 0.2)) { selection = index } } label: {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selection == index ? Color.white : Theme.secondary)
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background {
                            if selection == index {
                                Capsule().fill(Theme.surfaceStrong).matchedGeometryEffect(id: "pill", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.surface))
    }
}


// MARK: - Calendar panel parts

/// Today and the days ahead, like Apple's Calendar widget: the date and week up top, then each
/// day's events as cards in their calendar's colour.
struct AgendaColumn: View {
    @EnvironmentObject private var calendar: CalendarService
    var compact = false

    private var cal: Calendar { Calendar.current }

    private var groups: [(day: Date, events: [UpcomingEvent])] {
        let today = cal.startOfDay(for: calendar.now)
        var result: [(Date, [UpcomingEvent])] = []
        for event in calendar.agenda {
            let day = max(cal.startOfDay(for: event.start), today)
            if let index = result.firstIndex(where: { $0.0 == day }) { result[index].1.append(event) }
            else { result.append((day, [event])) }
        }
        return result.map { (day: $0.0, events: $0.1) }
    }

    var body: some View {
        let today = cal.startOfDay(for: calendar.now)
        let todays = groups.first { $0.day == today }?.events ?? []
        let later = groups.filter { $0.day != today }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(calendar.now.formatted(.dateTime.weekday(.abbreviated)).uppercased()).foregroundStyle(Theme.red)
                Text(calendar.now.formatted(.dateTime.day())).foregroundStyle(.white)
                Text("W\(cal.component(.weekOfYear, from: calendar.now))").foregroundStyle(Theme.red.opacity(0.65))
            }
            .font(.system(size: compact ? 13 : 15, weight: .bold, design: .rounded))

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if todays.isEmpty {
                            Text("No events").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.tertiary)
                        }
                        Spacer()
                        Button { calendar.newEvent() } label: {
                            Label(compact ? "New" : "New Event", systemImage: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Capsule().fill(Theme.red.opacity(0.16)))
                        }
                        .buttonStyle(PressableStyle())
                    }
                    ForEach(todays) { AgendaCard(event: $0, now: calendar.now, compact: compact) }
                    ForEach(later.prefix(6), id: \.day) { group in
                        Text(Self.dayTitle(group.day))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.tertiary)
                            .padding(.top, 2)
                        ForEach(group.events) { AgendaCard(event: $0, now: calendar.now, compact: compact) }
                    }
                    if later.isEmpty && todays.isEmpty {
                        Text("Nothing in the next two weeks.").font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInTomorrow(day) { return "TOMORROW, " + day.formatted(.dateTime.day().month(.abbreviated)).uppercased() }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased()
    }
}

private struct AgendaCard: View {
    let event: UpcomingEvent
    let now: Date
    var compact = false

    var body: some View {
        let tint = Color(nsColor: event.color)
        let bright = Color(nsColor: event.color.blended(withFraction: 0.4, of: .white) ?? event.color)
        HStack(spacing: 9) {
            Capsule().fill(tint).frame(width: 3.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: compact ? 12 : 13, weight: .semibold)).foregroundStyle(bright).lineLimit(1)
                Text(timeText).font(.system(size: compact ? 10 : 11, weight: .medium)).foregroundStyle(bright.opacity(0.8)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let url = event.meetingURL, !event.isAllDay, event.end > now {
                Button { NSWorkspace.shared.open(url) } label: {
                    Text("Join").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(Capsule().fill(tint))
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.vertical, compact ? 4 : 6)
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.16)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var timeText: String {
        if event.isAllDay { return "All day" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        if event.start <= now && event.end > now { return "Now · until \(end)" }
        return "\(start) – \(end)"
    }
}

/// The month like Apple's Calendar widget: today in a red circle, a dot under days with events,
/// weekends dimmed, with arrows to move between months and a button to open Calendar.
struct MonthGrid: View {
    @EnvironmentObject private var calendar: CalendarService
    var compact = false
    @ViewState private var offset = 0

    private var cal: Calendar { Calendar.current }

    var body: some View {
        let month = cal.date(byAdding: .month, value: offset, to: monthStart(calendar.now)) ?? calendar.now
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Spacer()
                circleButton("chevron.left") { withAnimation(.spring(duration: 0.3)) { offset -= 1 } }
                circleButton("chevron.right") { withAnimation(.spring(duration: 0.3)) { offset += 1 } }
                circleButton("arrow.up.left.and.arrow.down.right") { calendar.openCalendarApp() }
                Button { withAnimation(.spring(duration: 0.3)) { offset = 0 } } label: {
                    Text(month.formatted(.dateTime.month(.abbreviated)).uppercased())
                        .font(.system(size: compact ? 13 : 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.red)
                }
                .buttonStyle(.plain)
            }
            let symbols = orderedWeekdaySymbols
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.system(size: compact ? 9 : 11, weight: .semibold)).foregroundStyle(Theme.tertiary).frame(maxWidth: .infinity)
                }
            }
            let days = gridDays(for: month)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 1) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day) } else { Color.clear.frame(height: compact ? 18 : 22) }
                }
            }
            .id(offset)
            .transition(.blurReplace)
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let isToday = cal.isDateInToday(day)
        let weekend = cal.isDateInWeekend(day)
        let busy = calendar.busyDays.contains(cal.startOfDay(for: day))
        return VStack(spacing: 1) {
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: compact ? 10 : 12, weight: isToday ? .bold : .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isToday ? Color.white : (weekend ? Theme.tertiary : Color.white))
                .frame(width: compact ? 16 : 19, height: compact ? 16 : 19)
                .background(Circle().fill(isToday ? Theme.red : .clear))
            Circle().fill(busy && !isToday ? Theme.secondary : .clear).frame(width: 3, height: 3)
        }
        .frame(height: compact ? 18 : 22)
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: compact ? 8 : 10, weight: .bold))
                .frame(width: compact ? 18 : 22, height: compact ? 18 : 22)
                .background(Circle().fill(Theme.surfaceStrong))
        }
        .buttonStyle(PressableStyle())
    }

    private var orderedWeekdaySymbols: [String] {
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private func monthStart(_ date: Date) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
    }

    private func gridDays(for month: Date) -> [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = cal.component(.weekday, from: month)
        let leading = (weekday - cal.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: leading)
        for day in range { days.append(cal.date(byAdding: .day, value: day - 1, to: month)) }
        return days
    }
}
