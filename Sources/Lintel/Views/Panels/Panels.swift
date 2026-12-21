import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Now playing

struct MediaPanel: View {
    @EnvironmentObject private var media: MediaController

    var body: some View {
        if let track = media.nowPlaying {
            HStack(spacing: 16) {
                ArtworkView(image: media.artwork, size: 96, radius: 18)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    ProgressScrubber(duration: track.duration)
                    HStack(spacing: 8) {
                        Text(media.needsAutomationPermission
                             ? "Allow Lintel to control \(track.source.appName) in Privacy › Automation"
                             : "via \(track.source.appName)")
                            .font(.system(size: 11))
                            .foregroundStyle(media.needsAutomationPermission ? Theme.accent : Theme.tertiary)
                            .lineLimit(1)
                        Spacer()
                        IconButton(symbol: "backward.fill", label: "Previous track", size: 32) { media.previous() }
                        IconButton(
                            symbol: track.isPlaying ? "pause.fill" : "play.fill",
                            label: track.isPlaying ? "Pause" : "Play",
                            size: 38,
                            filled: true
                        ) { media.playPause() }
                        IconButton(symbol: "forward.fill", label: "Next track", size: 32) { media.next() }
                    }
                }
            }
        } else {
            EmptyStateView(symbol: "music.note", title: "Nothing playing", message: "Play something in Music or Spotify and it shows up here.") {
                HStack(spacing: 8) {
                    if media.isInstalled(.spotify) {
                        Button("Spotify") { media.openPlayer(.spotify) }.buttonStyle(PillButtonStyle())
                    }
                    Button("Music") { media.openPlayer(.music) }.buttonStyle(PillButtonStyle())
                }
            }
        }
    }
}

struct ProgressScrubber: View {
    let duration: Double
    @EnvironmentObject private var media: MediaController
    @State private var dragFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = media.position(at: context.date)
            let fraction = dragFraction ?? (duration > 0 ? position / duration : 0)
            VStack(spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surfaceStrong)
                        Capsule().fill(Theme.accent).frame(width: max(5, proxy.size.width * fraction))
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragFraction = min(1, max(0, value.location.x / proxy.size.width))
                            }
                            .onEnded { value in
                                let target = min(1, max(0, value.location.x / proxy.size.width))
                                media.seek(to: duration * target)
                                dragFraction = nil
                            }
                    )
                }
                .frame(height: 5)
                HStack {
                    Text(formatClock(duration * fraction))
                    Spacer()
                    Text("-" + formatClock(max(0, duration - duration * fraction)))
                }
                .font(.system(size: 10, design: .monospaced))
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
            if let first = calendar.events.first {
                HStack(alignment: .top, spacing: 14) {
                    EventCard(event: first, now: calendar.now)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(calendar.events.dropFirst()) { event in
                            HStack(spacing: 8) {
                                Circle().fill(Color(nsColor: event.color)).frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text(event.start.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.tertiary)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Button("Open Calendar") { calendar.openCalendarApp() }.buttonStyle(PillButtonStyle())
                    }
                    .frame(width: 170, alignment: .leading)
                }
            } else {
                EmptyStateView(symbol: "calendar", title: "Nothing in the next 12 hours", message: "Your next event shows here, with a Join button for video calls.") {
                    Button("Open Calendar") { calendar.openCalendarApp() }.buttonStyle(PillButtonStyle())
                }
            }
        } else if calendar.status == .notDetermined {
            EmptyStateView(symbol: "calendar", title: "See your next meeting here", message: "Lintel reads the calendars on this Mac. Nothing leaves it.") {
                Button("Allow access") { calendar.requestAccess() }.buttonStyle(PillButtonStyle(kind: .accent))
            }
        } else {
            EmptyStateView(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off", message: "Turn on full access for Lintel in Privacy & Security › Calendars.") {
                Button("Open Settings") { calendar.openPrivacySettings() }.buttonStyle(PillButtonStyle())
            }
        }
    }
}

struct EventCard: View {
    let event: UpcomingEvent
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(relativeLabel)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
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
                    Label("Join \(event.provider ?? "call")", systemImage: "video.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .accent))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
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
        if shelf.items.isEmpty {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundStyle(vm.isDropTargeted ? Theme.accent : Theme.tertiary)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Theme.accent)
                        Text("Drop files on the notch to park them here")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Drag them back out into any app when you need them.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(shelf.items.count == 1 ? "1 file on the shelf" : "\(shelf.items.count) files on the shelf")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    IconButton(symbol: "eye", label: "Quick Look all", size: 26) { shelf.quickLook(shelf.items) }
                    IconButton(symbol: "dot.radiowaves.up.forward", label: "AirDrop all", size: 26) { shelf.airDrop(shelf.items) }
                    IconButton(symbol: "trash", label: "Clear shelf", size: 26) { shelf.clear() }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items) { item in
                            ShelfTile(item: item)
                        }
                    }
                }
            }
        }
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    @EnvironmentObject private var shelf: ShelfStore
    @State private var isHovering = false

    var body: some View {
        let url = shelf.url(for: item)
        VStack(spacing: 6) {
            Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .data))
                .resizable()
                .frame(width: 46, height: 46)
            Text(item.name)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 86)
        }
        .padding(8)
        .frame(width: 104, height: 104)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isHovering ? Theme.surfaceStrong : Theme.surface))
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
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) { shelf.open(item) }
        .onDrag { url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { shelf.open(item) }
            Button("Quick Look") { shelf.quickLook([item]) }
            Button("Show in Finder") { shelf.reveal(item) }
            Button("AirDrop") { shelf.airDrop([item]) }
            Button("Copy") { shelf.copy([item]) }
            Divider()
            Button("Remove from Shelf", role: .destructive) { shelf.remove(item) }
        }
        .help(url.map { abbreviatePath($0.path) } ?? item.name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.name)
        .accessibilityHint("Double-click to open, drag to move it into another app")
    }
}

// MARK: - Agent desk

struct AgentPanel: View {
    @EnvironmentObject private var agents: AgentServer
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        if let request = agents.queue.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Theme.mint).frame(width: 6, height: 6)
                    Text(request.source.uppercased())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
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
                .frame(maxHeight: 54)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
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
                symbol: "exclamationmark.triangle",
                title: "The approval server isn't running",
                message: agents.lastError ?? "Check the port in Settings › Agents."
            ) {
                Button("Retry") { agents.start(port: settings.agentPort) }.buttonStyle(PillButtonStyle())
            }
        } else if !settings.agentServerEnabled {
            EmptyStateView(symbol: "terminal", title: "Agent approvals are off", message: "Turn them on to approve coding-agent commands from the notch.") {
                Button("Turn on") { settings.agentServerEnabled = true }.buttonStyle(PillButtonStyle(kind: .mint))
            }
        } else if let last = agents.history.first {
            EmptyStateView(
                symbol: last.decision == .allow ? "checkmark.circle" : (last.decision == .deny ? "xmark.circle" : "clock"),
                title: "No agent is waiting",
                message: "Last: \(last.request.title) (\(last.decision.rawValue), \(last.decidedAt.formatted(date: .omitted, time: .shortened)))"
            )
        } else {
            EmptyStateView(symbol: "terminal", title: "No agent is waiting", message: "Connect Claude Code or any script in Settings › Agents. Requests show up here.")
        }
    }
}

// MARK: - Focus

struct FocusPanel: View {
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                Circle().stroke(Theme.surfaceStrong, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: focus.progress)
                    .stroke(Theme.mint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(formatClock(focus.remaining))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 108, height: 108)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(formatClock(focus.remaining)) left")

            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Button(focus.isRunning ? "Pause" : (focus.isPaused ? "Resume" : "Start")) { focus.toggle() }
                        .buttonStyle(PillButtonStyle(kind: .mint))
                    Button("Reset") { focus.reset() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!focus.isRunning && !focus.isPaused)
                    if !focus.isRunning && !focus.isPaused {
                        IconButton(symbol: "minus", label: "Five minutes shorter", size: 28) { focus.adjust(byMinutes: -5) }
                        Text("\(settings.focusMinutes) min")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .frame(minWidth: 48)
                        IconButton(symbol: "plus", label: "Five minutes longer", size: 28) { focus.adjust(byMinutes: 5) }
                    }
                }
            }
        }
    }

    private var title: String {
        if focus.isRunning { return "Focusing" }
        if focus.isPaused { return "Paused" }
        if focus.finishedRecently { return "Session done. Take five." }
        return "Deep work"
    }

    private var subtitle: String {
        let count = focus.sessionsToday
        let sessions = count == 0 ? "No sessions yet today." : (count == 1 ? "1 session today." : "\(count) sessions today.")
        let shortcut = settings.focusStartShortcut.isEmpty ? "" : " Runs “\(settings.focusStartShortcut)” on start."
        return sessions + shortcut
    }
}

// MARK: - Clipboard

struct ClipboardPanel: View {
    @EnvironmentObject private var clipboard: ClipboardHistory
    @EnvironmentObject private var settings: SettingsStore
    @State private var copiedID: UUID?

    var body: some View {
        if !settings.clipboardEnabled {
            EmptyStateView(symbol: "doc.on.clipboard", title: "Clipboard history is off", message: "When it's on, Lintel keeps the last 30 bits of text you copied, in memory only.") {
                Button("Turn on") { settings.clipboardEnabled = true }.buttonStyle(PillButtonStyle(kind: .accent))
            }
        } else if clipboard.entries.isEmpty {
            EmptyStateView(symbol: "doc.on.clipboard", title: "Copy some text", message: "It shows up here. Passwords from password managers are skipped.")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Click to copy again")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    IconButton(symbol: "trash", label: "Clear history", size: 26) { clipboard.clear() }
                }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(clipboard.entries) { entry in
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
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surface))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
