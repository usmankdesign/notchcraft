import AppKit
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - System

/// CPU, memory, disk, network and connected devices, live.
struct SystemPanel: View {
    @EnvironmentObject private var stats: SystemStats
    @EnvironmentObject private var batteries: DeviceBatteries
    @EnvironmentObject private var system: SystemMonitor

    var body: some View {
        HStack(spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    metricHeader("CPU", symbol: "cpu", value: percent(stats.cpu), tint: Theme.mint)
                    Sparkline(values: stats.cpuHistory, tint: Theme.mint)
                        .frame(maxHeight: .infinity)
                    Text("Up \(formatUptime(stats.uptime))")
                        .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    meter("Memory", symbol: "memorychip", used: stats.memoryUsed, total: stats.memoryTotal, tint: Theme.blue)
                    meter("Disk", symbol: "internaldrive", used: stats.diskTotal - stats.diskFree, total: stats.diskTotal, tint: Theme.orange)
                    Spacer(minLength: 0)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Network", systemImage: "network")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                    rate("arrow.down", stats.downloadRate, Theme.mint)
                    rate("arrow.up", stats.uploadRate, Theme.blue)
                    Spacer(minLength: 0)
                    if let battery = system.battery {
                        Label("\(battery.level)%\(battery.isCharging ? " · charging" : "")", systemImage: battery.isCharging ? "battery.100percent.bolt" : "battery.75percent")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(battery.level <= 20 && !battery.isCharging ? Theme.red : Theme.secondary)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Devices", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                    if batteries.devices.isEmpty {
                        Text("No Bluetooth devices connected")
                            .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                    ForEach(batteries.devices.prefix(3)) { device in
                        HStack(spacing: 7) {
                            Image(systemName: device.symbol).frame(width: 18).foregroundStyle(Theme.blue)
                            Text(device.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer(minLength: 4)
                            if device.left != nil || device.right != nil {
                                Text([device.left.map { "L \($0)%" }, device.right.map { "R \($0)%" }, device.caseLevel.map { "Case \($0)%" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle((device.lowest ?? 100) <= 20 ? Theme.red : Theme.secondary)
                            } else if let main = device.main {
                                Text("\(main)%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(main <= 20 ? Theme.red : Theme.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .onAppear {
            stats.begin()
            batteries.refresh()
        }
        .onDisappear { stats.end() }
    }

    private func metricHeader(_ title: String, symbol: String, value: String, tint: Color) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            Spacer()
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
                .contentTransition(.numericText())
        }
    }

    private func meter(_ title: String, symbol: String, used: Double, total: Double, tint: Color) -> some View {
        let fraction = total > 0 ? min(max(used / total, 0), 1) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                Spacer()
                Text("\(bytes(used)) of \(bytes(total))").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.tertiary).monospacedDigit()
            }
            LevelBar(level: fraction, tint: tint).frame(height: 6)
        }
    }

    private func rate(_ symbol: String, _ value: Double, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
            Text(bytes(value) + "/s").font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
        }
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func bytes(_ value: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        return formatter.string(fromByteCount: Int64(max(0, value)))
    }

    private func formatUptime(_ seconds: TimeInterval) -> String {
        let days = Int(seconds) / 86_400, hours = Int(seconds) % 86_400 / 3600, minutes = Int(seconds) % 3600 / 60
        return days > 0 ? "\(days)d \(hours)h" : "\(hours)h \(minutes)m"
    }
}

struct Sparkline: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let points = values.enumerated().map { index, value in
                CGPoint(x: proxy.size.width * CGFloat(index) / CGFloat(max(1, values.count - 1)),
                        y: proxy.size.height * (1 - CGFloat(min(max(value, 0), 1))))
            }
            ZStack {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: CGPoint(x: first.x, y: proxy.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: points.last?.x ?? 0, y: proxy.size.height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
        .animation(.easeOut(duration: 0.4), value: values)
        .accessibilityHidden(true)
    }
}

// MARK: - Quick Toggles

/// One-tap switches: dark mode, keep awake, mic, desktop icons, hidden files, screen clean, colour picker and more.
struct TogglesPanel: View {
    @EnvironmentObject private var toggles: QuickToggles
    @EnvironmentObject private var settings: SettingsStore

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            tile("Dark Mode", symbol: toggles.darkMode ? "moon.fill" : "sun.max.fill", on: toggles.darkMode, tint: Theme.blue) { toggles.toggleDarkMode() }
            tile("Keep Awake", symbol: "cup.and.saucer.fill", on: toggles.keepAwake, tint: Theme.orange) { toggles.toggleKeepAwake() }
            tile("Mute Mic", symbol: toggles.micMuted ? "mic.slash.fill" : "mic.fill", on: toggles.micMuted, tint: Theme.red) { toggles.toggleMic() }
            tile("Hide Desktop", symbol: "menubar.dock.rectangle", on: toggles.desktopIconsHidden, tint: Theme.mint) { toggles.toggleDesktopIcons() }
            tile("Hidden Files", symbol: toggles.hiddenFilesShown ? "eye.fill" : "eye.slash.fill", on: toggles.hiddenFilesShown, tint: Theme.yellow) { toggles.toggleHiddenFiles() }
            if toggles.nightShiftAvailable {
                tile("Night Shift", symbol: toggles.nightShift ? "moon.circle.fill" : "moon.circle", on: toggles.nightShift, tint: Theme.orange) { toggles.toggleNightShift() }
            }
            if toggles.trueToneAvailable {
                tile("True Tone", symbol: "sun.max.circle.fill", on: toggles.trueTone, tint: Theme.yellow) { toggles.toggleTrueTone() }
            }
            tile("Screen Clean", symbol: "sparkles.rectangle.stack.fill", on: false, tint: Theme.blue) { toggles.screenClean() }
            tile("Colour Picker", symbol: "eyedropper.halffull", on: false, tint: Theme.mint) { toggles.pickColor() }
            tile("Screenshot", symbol: "camera.viewfinder", on: false, tint: Color.white) { toggles.screenshot() }
            tile("Lock Screen", symbol: "lock.fill", on: false, tint: Color.white) { toggles.lockScreen() }
            tile("Settings", symbol: "gearshape.fill", on: false, tint: Color.white) {
                NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
            }
        }
        .onAppear { toggles.refresh() }
    }

    private func tile(_ title: String, symbol: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Circle().fill(on ? tint : Theme.surfaceStrong)
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? Color.black : Color.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 38, height: 38)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(on ? Color.white : Theme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.card))
            .contentShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .animation(.spring(duration: 0.3, bounce: 0.3), value: on)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: - Translate

struct TranslatePanel: View {
    var body: some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            TranslateView()
        } else {
            EmptyStateView(symbol: "translate", title: "Translate needs macOS 15", message: "Update macOS to translate right in the notch, on device.") { EmptyView() }
        }
        #else
        EmptyStateView(symbol: "translate", title: "Translate isn't available", message: "This build was made without Apple's translation framework.") { EmptyView() }
        #endif
    }
}

#if canImport(Translation)
/// On-device translation with Apple's Translation framework: nothing leaves the Mac.
@available(macOS 15.0, *)
struct TranslateView: View {
    @ViewState private var input = ""
    @ViewState private var output = ""
    @ViewState private var target = "en"
    @ViewState private var configuration: TranslationSession.Configuration?
    @ViewState private var isWorking = false

    static let languages: [(String, String)] = [
        ("en", "English"), ("ur", "Urdu"), ("ar", "Arabic"), ("hi", "Hindi"), ("es", "Spanish"), ("fr", "French"),
        ("de", "German"), ("it", "Italian"), ("pt", "Portuguese"), ("tr", "Turkish"), ("ru", "Russian"),
        ("zh-Hans", "Chinese"), ("ja", "Japanese"), ("ko", "Korean"), ("nl", "Dutch"), ("id", "Indonesian"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Any language").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tertiary)
                        Spacer()
                        Button("Paste") {
                            input = NSPasteboard.general.string(forType: .string) ?? input
                            translate()
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                    TextField("Type or paste text", text: $input, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .lineLimit(4...6)
                        .onSubmit(translate)
                    Spacer(minLength: 0)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("", selection: $target) {
                            ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                        .onChange(of: target) { _, _ in translate() }
                        Spacer()
                        if isWorking { ProgressView().controlSize(.small) }
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(output, forType: .string)
                        }
                        .buttonStyle(PillButtonStyle(kind: .accent))
                        .disabled(output.isEmpty)
                    }
                    ScrollView {
                        Text(output.isEmpty ? "Translation appears here" : output)
                            .font(.system(size: 14))
                            .foregroundStyle(output.isEmpty ? Theme.tertiary : .white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .translationTask(configuration) { session in
            let text = input
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do {
                let response = try await session.translate(text)
                await MainActor.run {
                    output = response.targetText
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    output = "Couldn't translate: \(error.localizedDescription)"
                    isWorking = false
                }
            }
        }
    }

    private func translate() {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isWorking = true
        let language = Locale.Language(identifier: target)
        if configuration == nil || configuration?.target != language {
            configuration = TranslationSession.Configuration(source: nil, target: language)
        } else {
            configuration?.invalidate()
        }
    }
}
#endif

// MARK: - Home additions

/// What's live right now, from every app: calls, downloads and activities posted by other apps.
struct LiveNowStrip: View {
    @EnvironmentObject private var activities: ActivityCenter

    var body: some View {
        if !activities.activities.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(activities.activities.sorted { $0.priority > $1.priority }) { activity in
                        Button {
                            if let url = activity.url { NSWorkspace.shared.open(url) }
                            else if let bundle = activity.bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if let icon = activity.appIcon {
                                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                                } else {
                                    Image(systemName: activity.symbol).foregroundStyle(Theme.tint(activity.tint)).frame(width: 22)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(activity.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    if let subtitle = activity.subtitle {
                                        Text(subtitle).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                                    }
                                }
                                AppActivityTrailing(activity: activity, now: activities.tick)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Theme.card))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .frame(height: 40)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct WeatherCard: View {
    @EnvironmentObject private var weather: WeatherService

    var body: some View {
        Card {
            if let now = weather.current {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(Int(now.temperature.rounded()))°")
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(WeatherService.describe(now.code)).font(.system(size: 12, weight: .semibold))
                            Text("H \(Int(now.high.rounded()))°  L \(Int(now.low.rounded()))°")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        Image(systemName: WeatherService.symbol(for: now.code))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 22))
                    }
                    if !now.place.isEmpty {
                        Label(now.place, systemImage: "location.fill")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(now.hours.dropFirst().prefix(5)) { hour in
                            VStack(spacing: 3) {
                                Text(hour.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiary)
                                Image(systemName: WeatherService.symbol(for: hour.code))
                                    .symbolRenderingMode(.multicolor).font(.system(size: 12))
                                Text("\(Int(hour.temperature.rounded()))°").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.system(size: 22))
                    Text(weather.needsPermission ? "Weather needs your location" : "Getting weather…")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                    if weather.needsPermission {
                        Button("Allow") { weather.requestPermission() }.buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
        .onAppear { weather.refreshIfNeeded() }
    }
}

// MARK: - Shortcuts

/// Every Shortcut on the Mac, searchable, with pins for the ones you use most.
struct ShortcutsPanel: View {
    @EnvironmentObject private var shortcuts: ShortcutsStore
    @ViewState private var query = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.tertiary)
                TextField("Search Shortcuts", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                Spacer()
                Button("Open Shortcuts") { shortcuts.openShortcutsApp() }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Theme.card))

            if shortcuts.all.isEmpty {
                EmptyStateView(symbol: "square.2.layers.3d.fill", title: "No Shortcuts yet", message: "Make one in the Shortcuts app and it shows up here, ready to run from the notch.") { EmptyView() }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(filtered, id: \.self) { name in
                            ShortcutTile(name: name)
                        }
                    }
                }
            }
        }
        .onAppear { shortcuts.reload(force: true) }
    }

    private var filtered: [String] {
        let list = shortcuts.featured
        guard !query.isEmpty else { return list }
        return list.filter { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct ShortcutTile: View {
    let name: String
    var compact = false
    @EnvironmentObject private var shortcuts: ShortcutsStore

    var body: some View {
        let isPinned = shortcuts.pinned.contains(name)
        Button { shortcuts.run(name) } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).fill(color(for: name).gradient)
                    if shortcuts.running == name {
                        ProgressView().controlSize(.mini).tint(.white)
                    } else {
                        Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 24, height: 24)
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if isPinned && !compact {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: compact ? 32 : 40)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Theme.card))
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button(isPinned ? "Unpin" : "Pin to Home") { shortcuts.togglePin(name) }
            Button("Run") { shortcuts.run(name) }
        }
        .help("Run \(name)")
    }

    /// A steady colour per shortcut, so the same one always looks the same.
    private func color(for name: String) -> Color {
        let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}

struct ShortcutsCard: View {
    @EnvironmentObject private var shortcuts: ShortcutsStore

    var body: some View {
        Card(padding: 8) {
            VStack(spacing: 6) {
                if shortcuts.featured.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "square.2.layers.3d.fill").font(.system(size: 18)).foregroundStyle(Theme.accent)
                        Text("Your Shortcuts show here").font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(shortcuts.featured.prefix(4), id: \.self) { ShortcutTile(name: $0, compact: true) }
                    Spacer(minLength: 0)
                }
            }
        }
        .onAppear { shortcuts.reload() }
    }
}

// MARK: - Small widgets for Home

struct SystemMiniCard: View {
    @EnvironmentObject private var stats: SystemStats

    var body: some View {
        HStack(spacing: 8) {
            tile("cpu", stats.cpu, stats.cpuHistory, Theme.mint)
            tile("memorychip", stats.memoryTotal > 0 ? stats.memoryUsed / stats.memoryTotal : 0, stats.memoryHistory, Theme.blue)
        }
        .onAppear { stats.begin() }
        .onDisappear { stats.end() }
    }

    private func tile(_ symbol: String, _ value: Double, _ history: [Double], _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tint).contentTransition(.numericText())
            }
            Sparkline(values: history, tint: tint).frame(maxHeight: .infinity)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

struct TogglesMiniCard: View {
    @EnvironmentObject private var toggles: QuickToggles

    var body: some View {
        Card(padding: 8) {
            VStack(spacing: 6) {
                row("Keep Awake", symbol: "cup.and.saucer.fill", on: toggles.keepAwake, tint: Theme.orange) { toggles.toggleKeepAwake() }
                row("Dark Mode", symbol: "moon.fill", on: toggles.darkMode, tint: Theme.blue) { toggles.toggleDarkMode() }
                row("Mute Mic", symbol: "mic.slash.fill", on: toggles.micMuted, tint: Theme.red) { toggles.toggleMic() }
            }
        }
        .onAppear { toggles.refresh() }
    }

    private func row(_ title: String, symbol: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? Color.black : Color.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(on ? tint : Theme.surfaceStrong))
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .animation(.spring(duration: 0.3, bounce: 0.3), value: on)
    }
}

// MARK: - Prompter

/// A teleprompter in the notch: your script scrolls right under the camera, so you keep eye contact on calls and recordings.
struct PrompterPanel: View {
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var isRunning = false
    @ViewState private var offset: CGFloat = 0
    @ViewState private var editing = false
    @ViewState private var contentHeight: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 8) {
                IconButton(symbol: isRunning ? "pause.fill" : "play.fill", label: isRunning ? "Pause" : "Start scrolling", size: 34, filled: true) {
                    if settings.prompterText.isEmpty { editing = true } else { isRunning.toggle() }
                }
                IconButton(symbol: "backward.end.fill", label: "Back to the start", size: 28) {
                    isRunning = false
                    offset = 0
                }
                IconButton(symbol: editing ? "checkmark" : "pencil", label: editing ? "Done editing" : "Edit the script", size: 28) {
                    editing.toggle()
                    if editing { isRunning = false }
                }
            }
            if editing || settings.prompterText.isEmpty {
                TextEditor(text: $settings.prompterText)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.card))
                    .overlay(alignment: .topLeading) {
                        if settings.prompterText.isEmpty {
                            Text("Paste or type your script, then press play")
                                .font(.system(size: 14)).foregroundStyle(Theme.tertiary)
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                GeometryReader { proxy in
                    TimelineView(.animation(paused: !isRunning)) { context in
                        Text(settings.prompterText)
                            .font(.system(size: settings.prompterSize, weight: .semibold, design: .rounded))
                            .lineSpacing(settings.prompterSize * 0.3)
                            .frame(width: proxy.size.width, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { text in Color.clear.preference(key: PrompterHeightKey.self, value: text.size.height) })
                            .offset(y: proxy.size.height * 0.35 - offset)
                            .onChange(of: context.date) { _, _ in step(visible: proxy.size.height) }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .onPreferenceChange(PrompterHeightKey.self) { contentHeight = $0 }
                    .gesture(DragGesture().onChanged { value in
                        offset = max(0, offset - value.translation.height / 8)
                    })
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Speed").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                Slider(value: $settings.prompterSpeed, in: 0.3...3)
                Text("Text size").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                Slider(value: $settings.prompterSize, in: 14...34)
            }
            .frame(width: 140)
        }
    }

    private func step(visible: CGFloat) {
        guard isRunning else { return }
        offset += CGFloat(settings.prompterSpeed) * 0.5
        if offset > contentHeight + visible * 0.2 { isRunning = false }
    }
}

private struct PrompterHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
