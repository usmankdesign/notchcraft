import AppKit
import SwiftUI

// MARK: - Commands

/// A command palette in the notch: type to find a window layout, a switch, a Shortcut, an app or a panel,
/// then press Return or click. Window layouts act on the app you were using before the notch opened.
struct CommandsPanel: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var toggles: QuickToggles
    @EnvironmentObject private var shortcuts: ShortcutsStore
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var query = ""
    @FocusState private var focused: Bool

    struct Command: Identifiable {
        let id: String
        let title: String
        let kind: String
        let symbol: String
        let run: () -> Void
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                TextField("Search windows, switches, Shortcuts, apps…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .focused($focused)
                    .onSubmit { results.first?.run() }
                if !WindowManager.isTrusted {
                    Button("Allow window control") { WindowManager.askForPermission() }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Theme.surface))

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(results) { command in
                        Button(action: command.run) {
                            HStack(spacing: 10) {
                                Image(systemName: command.symbol)
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(Theme.surfaceStrong))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(command.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Text(command.kind).font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Theme.card))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .onAppear { focused = true; toggles.refresh() }
    }

    private var results: [Command] {
        let all = commands
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return Array(all.prefix(18)) }
        return all.filter { command in
            let haystack = (command.title + " " + command.kind).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private var commands: [Command] {
        var list: [Command] = WindowManager.Action.allCases.map { action in
            Command(id: "window." + action.rawValue, title: action.title, kind: "Window", symbol: action.symbol) {
                vm.close()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    WindowManager.perform(action)
                }
            }
        }
        list += [
            Command(id: "t.dark", title: "Dark Mode", kind: "Switch", symbol: "moon.fill") { toggles.toggleDarkMode() },
            Command(id: "t.awake", title: "Keep Awake", kind: "Switch", symbol: "cup.and.saucer.fill") { toggles.toggleKeepAwake() },
            Command(id: "t.mic", title: "Mute Microphone", kind: "Switch", symbol: "mic.slash.fill") { toggles.toggleMic() },
            Command(id: "t.lock", title: "Lock Screen", kind: "Action", symbol: "lock.fill") { toggles.lockScreen() },
            Command(id: "t.shot", title: "Screenshot", kind: "Action", symbol: "camera.viewfinder") { toggles.screenshot() },
            Command(id: "t.color", title: "Colour Picker", kind: "Action", symbol: "eyedropper.halffull") { toggles.pickColor() },
        ]
        if toggles.nightShiftAvailable {
            list.append(Command(id: "t.night", title: "Night Shift", kind: "Switch", symbol: "moon.circle.fill") { toggles.toggleNightShift() })
        }
        if toggles.trueToneAvailable {
            list.append(Command(id: "t.tone", title: "True Tone", kind: "Switch", symbol: "sun.max.circle.fill") { toggles.toggleTrueTone() })
        }
        for profile in settings.profiles {
            list.append(Command(id: "p." + profile.name, title: profile.name, kind: "Profile", symbol: "person.crop.square.fill") { settings.apply(profile) })
        }
        for tab in settings.tabs where tab != .commands {
            list.append(Command(id: "tab." + tab.rawValue, title: tab.title, kind: "Panel", symbol: tab.symbol) { vm.open(tab: tab) })
        }
        for name in shortcuts.all.prefix(60) {
            list.append(Command(id: "s." + name, title: name, kind: "Shortcut", symbol: "square.2.layers.3d.fill") { shortcuts.run(name) })
        }
        for app in InstalledApps.shared.apps {
            list.append(Command(id: "a." + app.path, title: app.name, kind: "App", symbol: "app.fill") {
                vm.close()
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
            })
        }
        return list
    }
}

/// Apps in /Applications and ~/Applications, listed once and kept for the session.
@MainActor
final class InstalledApps {
    static let shared = InstalledApps()
    struct App { let name: String; let path: String }
    private(set) lazy var apps: [App] = {
        var result: [App] = []
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for root in roots {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where name.hasSuffix(".app") {
                result.append(App(name: String(name.dropLast(4)), path: root + "/" + name))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()
}

// MARK: - AI usage

struct AIUsageWidget: View {
    @EnvironmentObject private var usage: AIUsage

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("AI usage", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                if !usage.hasAnything {
                    Text("Use Claude Code or Codex and your limits show here.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let claude = usage.claude {
                    row(title: "Claude Code", value: Self.tokens(claude.tokens) + " tokens", detail: "Window ends " + claude.endsAt.formatted(date: .omitted, time: .shortened), percent: nil)
                } else if usage.claudeInstalled {
                    row(title: "Claude Code", value: usage.claudeRunning ? "Running" : "Idle", detail: usage.claudeRunning ? "Active now" : "No use in the last 5 hours", percent: nil)
                }
                if let cursor = usage.cursor {
                    row(title: "Cursor", value: "\(Int(max(0, 100 - cursor.usedPercent).rounded()))% left", detail: cursor.resetsAt.map { "Monthly · resets " + Self.relative($0) } ?? "Monthly", percent: cursor.usedPercent / 100)
                }
                ForEach(usage.codex, id: \.label) { limit in
                    row(title: "Codex · \(limit.label)", value: "\(Int(limit.usedPercent.rounded()))%", detail: limit.resetsAt.map { "Resets " + Self.relative($0) } ?? "", percent: limit.usedPercent / 100)
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear { usage.refresh() }
    }

    private func row(title: String, value: String, detail: String, percent: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(value).font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit()
            }
            if let percent {
                LevelBar(level: min(1, max(0, percent)), tint: percent > 0.85 ? Theme.red : percent > 0.6 ? Theme.orange : Theme.mint)
                    .frame(height: 5)
            }
            if !detail.isEmpty {
                Text(detail).font(.system(size: 10)).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
        }
    }

    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1000 { return String(format: "%.0fk", Double(count) / 1000) }
        return "\(count)"
    }

    static func relative(_ date: Date) -> String {
        let seconds = date.timeIntervalSinceNow
        if seconds < 3600 { return "in \(max(1, Int(seconds / 60))) min" }
        if seconds < 86400 { return "at " + date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

// MARK: - Lyrics

struct LyricsWidget: View {
    @EnvironmentObject private var lyrics: LyricsService
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Card {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    Label(media.nowPlaying?.title ?? "Lyrics", systemImage: "quote.bubble.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    content(at: media.position(at: context.date))
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder private func content(at position: Double) -> some View {
        switch lyrics.state {
        case .off:
            Text(settings.lyricsEnabled ? "Play a song to see its lyrics." : "Turn on lyrics in Settings › Media.")
                .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        case .loading:
            Text("Finding lyrics…").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        case .none:
            Text("No lyrics for this song.").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        case .plain(let text):
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(4)
        case .synced:
            let lines = lyrics.lines(at: position)
            VStack(alignment: .leading, spacing: 4) {
                Text(lines.current ?? "♪")
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(2)
                    .contentTransition(.opacity)
                    .id(lines.current)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                if let next = lines.next {
                    Text(next).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.tertiary).lineLimit(1)
                }
            }
            .animation(.spring(duration: 0.35, bounce: 0.1), value: lines.current)
        }
    }
}

/// Lyrics beside the track in Now Playing, with the music's wave glowing behind them, like MacNotch's.
struct LyricsColumn: View {
    @EnvironmentObject private var lyrics: LyricsService
    @EnvironmentObject private var media: MediaController

    var body: some View {
        ZStack(alignment: .topLeading) {
            EqualizerView(isPlaying: media.isPlaying, tint: media.artworkTint.opacity(0.5), height: 70, bars: 7)
                .scaleEffect(x: 3.2, y: 1, anchor: .center)
                .blur(radius: 10)
                .opacity(0.55)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    Text("LYRICS").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.tertiary)
                    content(at: media.position(at: context.date))
                    Spacer(minLength: 0)
                }
            }
        }
        .clipped()
    }

    @ViewBuilder private func content(at position: Double) -> some View {
        switch lyrics.state {
        case .off, .none:
            Text("No lyrics for this song.").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        case .loading:
            Text("Finding lyrics…").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        case .plain(let text):
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(5)
        case .synced:
            let lines = lyrics.lines(at: position)
            VStack(alignment: .leading, spacing: 5) {
                Text(lines.current ?? "♪")
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(3)
                    .id(lines.current)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                if let next = lines.next {
                    Text(next).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.tertiary).lineLimit(2)
                }
            }
            .animation(.spring(duration: 0.35, bounce: 0.1), value: lines.current)
        }
    }
}

/// One lyric line under the controls in the Now Playing panel.
struct LyricLine: View {
    @EnvironmentObject private var lyrics: LyricsService
    @EnvironmentObject private var media: MediaController

    var body: some View {
        if case .synced = lyrics.state {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let line = lyrics.lines(at: media.position(at: context.date)).current
                Text(line ?? " ")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                    .id(line)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: line)
            }
        }
    }
}

// MARK: - Widget editor

/// Drag widgets to reorder them, remove them, or add new ones, right on Home.
struct WidgetEditor: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var dragging: HomeWidget?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Drag to reorder. Click − to remove, + to add.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                Spacer()
                Button("Done") { vm.isPinned = false; withAnimation(.spring(duration: 0.35)) { vm.isEditingWidgets = false } }
                    .buttonStyle(PillButtonStyle())
            }
            HStack(spacing: 10) {
                ForEach(settings.homeWidgets) { widget in
                    tile(widget, added: true)
                        .opacity(dragging == widget ? 0.4 : 1)
                        .onDrag {
                            dragging = widget
                            return NSItemProvider(object: widget.rawValue as NSString)
                        }
                        .onDrop(of: [.text], delegate: ReorderDelegate(target: widget, dragging: $dragging, settings: settings))
                }
                Spacer(minLength: 0)
            }
            .frame(height: 74)
            let available = HomeWidget.allCases.filter { !settings.homeWidgets.contains($0) }
            if !available.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(available) { widget in tile(widget, added: false) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func tile(_ widget: HomeWidget, added: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: widget.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 18)
            Text(widget.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Button {
                withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                    if added { settings.homeWidgets.removeAll { $0 == widget } }
                    else { settings.homeWidgets.append(widget) }
                }
            } label: {
                Image(systemName: added ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(added ? Theme.red : Theme.mint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: added ? 74 : 36)
        .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
    }
}

private struct ReorderDelegate: DropDelegate {
    let target: HomeWidget
    @Binding var dragging: HomeWidget?
    let settings: SettingsStore

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = settings.homeWidgets.firstIndex(of: dragging),
              let to = settings.homeWidgets.firstIndex(of: target) else { return }
        withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
            settings.homeWidgets.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - AI limits

/// Each coding agent's limits as rings, like Apple's Activity rings: how much is left, when it resets,
/// and a colour that turns orange then red as you get close. Read from the agents' own local logs.
struct AILimitsView: View {
    @EnvironmentObject private var usage: AIUsage

    var body: some View {
        if !usage.hasAnything {
            EmptyStateView(symbol: "gauge.with.dots.needle.33percent", title: "No limits to show yet", message: "Use Claude Code or Codex on this Mac and how much is left shows here, with when it resets.") {
                Button("Check Again") { usage.refresh() }.buttonStyle(PillButtonStyle())
            }
        } else {
            HStack(alignment: .top, spacing: 30) {
                Spacer(minLength: 0)
                if usage.claudeInstalled || usage.claude != nil {
                    let window = usage.claude
                    LimitRing(
                        title: "Claude",
                        glyph: "asterisk",
                        brand: Color(red: 0.85, green: 0.47, blue: 0.34),
                        fraction: window.map { max(0, $0.endsAt.timeIntervalSinceNow) / (5 * 3600) } ?? (usage.claudeRunning ? 1 : 0.0001),
                        headline: usage.claudeRunning ? "Running" : (window == nil ? "Idle" : "Window open"),
                        detail: window.map { AIUsageWidget.tokens($0.tokens) + " tokens · ends " + $0.endsAt.formatted(date: .omitted, time: .shortened) } ?? (usage.claudeRunning ? "Active now" : "No use in the last 5 hours"),
                        caption: nil,
                        warns: false,
                        dimmed: !usage.claudeRunning && window == nil
                    )
                }
                if let cursor = usage.cursor {
                    let left = max(0, 100 - cursor.usedPercent)
                    LimitRing(
                        title: "Cursor",
                        glyph: "cube.fill",
                        brand: Color(white: 0.92),
                        fraction: left / 100,
                        headline: "\(Int(left.rounded()))% left",
                        detail: cursor.resetsAt.map { "Monthly · resets " + AIUsageWidget.relative($0) } ?? "Monthly",
                        caption: cursor.plan.map { $0.capitalized },
                        warns: true
                    )
                }
                ForEach(usage.codex, id: \.label) { limit in
                    let left = max(0, 100 - limit.usedPercent)
                    LimitRing(
                        title: "Codex · \(limit.label)",
                        glyph: "chevron.left.forwardslash.chevron.right",
                        brand: Color(white: 0.9),
                        fraction: left / 100,
                        headline: "\(Int(left.rounded()))% left",
                        detail: limit.resetsAt.map { "Resets " + AIUsageWidget.relative($0) } ?? "",
                        caption: nil,
                        warns: true
                    )
                }
                Spacer(minLength: 0)
            }
            .onAppear { usage.refresh() }
        }
    }
}

private struct LimitRing: View {
    let title: String
    let glyph: String
    let brand: Color
    /// What's left, 0...1.
    let fraction: Double
    let headline: String
    let detail: String
    let caption: String?
    /// Whether the ring turns orange and red as it runs low (a time window doesn't).
    let warns: Bool
    var dimmed: Bool = false
    @ViewState private var shown: Double = 0

    private var tint: Color {
        guard warns else { return brand }
        return fraction < 0.15 ? Theme.red : fraction < 0.35 ? Theme.orange : Theme.mint
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(tint.opacity(0.16), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: shown)
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.45), radius: 6)
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(brand.opacity(0.18))
                    .frame(width: 32, height: 32)
                    .overlay(Image(systemName: glyph).font(.system(size: 15, weight: .bold)).foregroundStyle(brand))
            }
            .frame(width: 62, height: 62)
            .opacity(dimmed ? 0.55 : 1)
            VStack(spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(headline).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(tint).monospacedDigit()
                if !detail.isEmpty { Text(detail).font(.system(size: 10)).foregroundStyle(Theme.tertiary).lineLimit(1) }
                if let caption { Text(caption).font(.system(size: 10)).foregroundStyle(Theme.tertiary).lineLimit(1) }
            }
            .frame(width: 140)
        }
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.15)) { shown = fraction } }
        .onChange(of: fraction) { _, value in withAnimation(.spring(duration: 0.6)) { shown = value } }
    }
}


/// "Updated 17:11" with a refresh arrow, beside the Activity / Limits switch.
struct AIUsageUpdatedButton: View {
    @EnvironmentObject private var usage: AIUsage

    var body: some View {
        if let read = usage.lastRead {
            Button { usage.refresh() } label: {
                Label("Updated " + read.formatted(date: .omitted, time: .shortened), systemImage: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
            .buttonStyle(.plain)
            .help("Check limits again")
        }
    }
}
