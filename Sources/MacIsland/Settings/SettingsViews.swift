import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController {
    private let services: Services
    private var window: NSWindow?

    init(services: Services) {
        self.services = services
    }

    func show() {
        if window == nil {
            let root = SettingsView()
                .environmentObject(services.settings)
                .environmentObject(services.mirror)
                .environmentObject(services.notices)
                .environmentObject(services.calendar)
                .environmentObject(services.reminders)
                .environmentObject(services.weather)
                .environmentObject(services.batteries)
                .environmentObject(services.agents)
                .environmentObject(services.focus)
                .environmentObject(services.launch)
                .environmentObject(services.media)
                .environmentObject(services.updater)
                .environmentObject(services.pulls)
            let controller = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: controller)
            window.title = "\(AppInfo.name) Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 780, height: 580))
            window.minSize = NSSize(width: 700, height: 480)
            window.center()
            window.setFrameAutosaveName("SettingsWindow")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

enum AppInfo {
    static var name: String {
        Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "MacIsland"
    }

    static var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "Version \(short) (\(build))"
        case let (short?, nil): return "Version \(short)"
        default: return "Development build"
        }
    }
}

// MARK: - Layout, in the style of System Settings

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, notch, behavior, activities, notifications, panels, media, shelf, meetings, agents, pulls, health, timers, launcher, shortcuts, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .notch: "Notch & Displays"
        case .behavior: "Behavior"
        case .notifications: "Notifications"
        case .shortcuts: "Keyboard Shortcuts"
        case .permissions: "Permissions"
        case .activities: "Live Activities"
        case .panels: "Panels & Widgets"
        case .media: "Now Playing"
        case .shelf: "Shelf & Files"
        case .meetings: "Meetings"
        case .pulls: "Pull Requests"
        case .health: "Health & Breaks"
        case .agents: "Agents"
        case .timers: "Timers & Focus"
        case .launcher: "Launcher"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.fill"
        case .notch: "macbook"
        case .behavior: "cursorarrow.motionlines"
        case .notifications: "bell.badge.fill"
        case .shortcuts: "command"
        case .permissions: "hand.raised.fill"
        case .activities: "bell.badge.fill"
        case .panels: "square.grid.2x2.fill"
        case .media: "play.fill"
        case .shelf: "tray.full.fill"
        case .meetings: "waveform.badge.mic"
        case .agents: "terminal.fill"
        case .pulls: "arrow.triangle.pull"
        case .health: "heart.fill"
        case .timers: "timer"
        case .launcher: "square.stack.3d.up.fill"
        case .about: "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .appearance: .indigo
        case .notch: .blue
        case .behavior: .teal
        case .notifications: .red
        case .shortcuts: .gray
        case .permissions: .blue
        case .activities: .red
        case .panels: .teal
        case .media: .pink
        case .shelf: .orange
        case .meetings: .purple
        case .pulls: .indigo
        case .health: .pink
        case .agents: .green
        case .timers: .purple
        case .launcher: .cyan
        case .about: .gray
        }
    }

    /// One line under the pane's big icon, the way iOS Settings explains each page.
    var blurb: String {
        switch self {
        case .general: "Profiles, start at login and the basics."
        case .appearance: "Corners, glass, size and how the notch looks."
        case .notch: "Displays, Apple's Dynamic Island and the Lock Screen."
        case .behavior: "Hover, clicks, gestures and when the notch opens."
        case .notifications: "Every app's notifications, quiet time and summaries."
        case .shortcuts: "Keys for the notch, dictation and windows."
        case .permissions: "What MacIsland can use, and why."
        case .activities: "Calls, downloads, AirDrop, recordings and other live events."
        case .panels: "The panels you see and Home's widgets."
        case .media: "Now Playing, the music wave and lyrics."
        case .shelf: "Files you drop on the notch."
        case .meetings: "Live transcript, answers to their questions, and notes after every call."
        case .pulls: "Pull requests to review, yours, and their pipelines."
        case .health: "Break reminders, water and how long you sit."
        case .agents: "Approve Claude Code, Codex and scripts from the notch."
        case .timers: "Focus sessions, breaks and timers."
        case .launcher: "Apps and folders a click away."
        case .about: "Version, updates and the open-source project."
        }
    }

    /// Extra words each pane can be found by.
    var keywords: String {
        switch self {
        case .general: "login launch profile work personal language"
        case .appearance: "radius corner roundness glass blur style size theme dark"
        case .notch: "display monitor island companion lock screen widgets external"
        case .behavior: "hover delay click haptics scroll gesture close"
        case .notifications: "whatsapp slack mail message quiet focus full screen summary mute"
        case .shortcuts: "hotkey keyboard dictation voice window layout half"
        case .permissions: "accessibility disk access microphone calendar location bluetooth"
        case .activities: "call timer download airdrop recording bluetooth battery charging"
        case .panels: "tabs widgets home edit order ai usage"
        case .media: "music spotify wave spectrum lyrics artwork"
        case .shelf: "files drop airdrop tray"
        case .meetings: "meeting notes transcript copilot granola hedy call zoom answer api key"
        case .pulls: "github gitlab bitbucket pull merge request review ci pipeline token"
        case .health: "break sitting water stretch breathe eyes posture reminder"
        case .agents: "claude code codex cursor approve limits usage"
        case .timers: "pomodoro focus break timer"
        case .launcher: "apps folders launch"
        case .about: "version update github license"
        }
    }

    static let groups: [[SettingsPane]] = [
        [.general, .appearance, .notch, .behavior],
        [.activities, .notifications, .panels],
        [.media, .shelf, .meetings, .agents, .pulls, .health, .timers, .launcher],
        [.shortcuts, .permissions, .about]
    ]
}

/// The coloured rounded-square icon System Settings uses beside each pane.
struct SettingsIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(tint.gradient)
            )
            .accessibilityHidden(true)
    }
}

struct SettingsView: View {
    @ViewState private var selection: SettingsPane? = .general
    @ViewState private var query = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if query.isEmpty {
                    Section {
                        AppCard().tag(SettingsPane.about)
                    }
                }
                ForEach(Array(filteredGroups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { pane in
                            Label {
                                Text(pane.title).font(.system(size: 13))
                            } icon: {
                                SettingsIcon(symbol: pane.symbol, tint: pane.tint, size: 24)
                            }
                            .padding(.vertical, 2)
                            .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
        } detail: {
            let pane = selection ?? .general
            VStack(spacing: 0) {
                PaneHero(pane: pane)
                detail(for: pane)
                    .formStyle(.grouped)
            }
            .navigationTitle(pane.title)
            .onReceive(NotificationCenter.default.publisher(for: .macislandShowPane)) { note in
                if let raw = note.object as? String, let pane = SettingsPane(rawValue: raw) { selection = pane }
            }
        }
        .frame(minWidth: 740, minHeight: 520)
        .onChange(of: query) { _, text in
            // Jump to the first match as you type, like iOS's Settings search.
            if !text.isEmpty, let first = filteredGroups.first?.first { selection = first }
        }
    }

    private var filteredGroups: [[SettingsPane]] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return SettingsPane.groups }
        return SettingsPane.groups
            .map { group in group.filter { pane in
                let text = (pane.title + " " + pane.blurb + " " + pane.keywords).lowercased()
                return words.allSatisfy { text.contains($0) }
            } }
            .filter { !$0.isEmpty }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralPane()
        case .appearance: AppearancePane()
        case .notch: NotchPane()
        case .behavior: BehaviorPane()
        case .notifications: NotificationsPane()
        case .shortcuts: ShortcutsPane()
        case .permissions: PermissionsPane()
        case .activities: ActivitiesPane()
        case .panels: PanelsPane()
        case .media: MediaPane()
        case .shelf: ShelfPane()
        case .meetings: MeetingsPane()
        case .pulls: PullRequestsPane()
        case .health: HealthPane()
        case .agents: AgentsPane()
        case .timers: TimersPane()
        case .launcher: LauncherPane()
        case .about: AboutPane()
        }
    }
}

/// The card at the top of the sidebar, like the Apple Account row in iOS Settings.
struct AppCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text(AppInfo.name).font(.system(size: 14, weight: .semibold))
                Text("Open source · " + AppInfo.version.replacingOccurrences(of: "Version ", with: "v"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
    }
}

/// The top of each pane: a big icon, its name and one line about it, as iOS Settings opens its pages.
struct PaneHero: View {
    let pane: SettingsPane

    var body: some View {
        VStack(spacing: 8) {
            SettingsIcon(symbol: pane.symbol, tint: pane.tint, size: 54)
                .shadow(color: pane.tint.opacity(0.35), radius: 8, y: 3)
            Text(pane.title).font(.system(size: 20, weight: .bold))
            Text(pane.blurb)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 4)
        .id(pane)
        .transition(.opacity)
    }
}

/// A row label with a small icon tile, as in System Settings lists.
struct IconRow: View {
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            SettingsIcon(symbol: symbol, tint: tint, size: 24)
        }
    }
}

// MARK: - General

struct GeneralPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var loginError: String?
    @ViewState private var newProfile = ""

    var body: some View {
        Form {
            Section {
                ForEach(settings.profiles) { profile in
                    HStack {
                        IconRow(title: profile.name, symbol: settings.activeProfile == profile.name ? "checkmark.circle.fill" : "person.crop.square", tint: settings.activeProfile == profile.name ? .green : .gray)
                        Spacer()
                        Button("Use") { settings.apply(profile) }.disabled(settings.activeProfile == profile.name)
                        Button("Update") { settings.saveProfile(named: profile.name) }
                        Button(role: .destructive) { settings.deleteProfile(profile) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("New profile, like Work or Personal", text: $newProfile)
                    Button("Save Current Setup") { settings.saveProfile(named: newProfile); newProfile = "" }
                        .disabled(newProfile.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Profiles")
            } footer: {
                Text("A profile keeps your panels, Home widgets, notification and quiet-time switches and the music activity. Switch from here, from the notch's right-click menu or from Commands.")
            }
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { enabled in
                        do {
                            try settings.setLaunchAtLogin(enabled)
                            loginError = nil
                        } catch {
                            loginError = "Couldn't change this: \(error.localizedDescription)"
                        }
                    }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Open when the pointer reaches the notch", isOn: $settings.openOnHover)
                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0...0.8, step: 0.05)
                            .frame(width: 180)
                        Text(String(format: "%.2f s", settings.hoverDelay))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle("Stay open while typing in the notch", isOn: $settings.keepOpenWhileTyping)
                Toggle("Swipe left or right with two fingers to change panels", isOn: $settings.swipeBetweenTabs)
                Toggle("Haptic feedback", isOn: $settings.hapticsEnabled)
            } header: {
                Text("Opening")
            }

            Section {
                LabeledContent("Open or close the notch", value: "⌥ Space")
                LabeledContent("Close", value: "Esc")
                LabeledContent("Approve or deny an agent", value: "⌘↩  /  ⌘⌫")
            } header: {
                Text("Keyboard")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

struct AppearancePane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $settings.style) {
                    ForEach(NotchStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Size when open", selection: $settings.size) {
                    ForEach(NotchSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Corner roundness") {
                    HStack {
                        Slider(value: $settings.cornerRadius, in: 8...36, step: 1).frame(width: 200)
                        Text("\(Int(settings.cornerRadius)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            } header: {
                Text("Open notch")
            } footer: {
                Text("Corner roundness sets the curves where the notch meets the top of the screen. Match it to your display's own rounded corners. Glass uses Liquid Glass on macOS 26 and later, and a frosted material on earlier versions. Colors follow your accent color in System Settings › Appearance.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Notch and displays

struct NotchPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.companionMode) { IconRow(title: "This Mac has Apple's Dynamic Island", symbol: "capsule.fill", tint: .gray) }
            } header: {
                Text("Companion mode")
            } footer: {
                Text("On a MacBook Pro with Apple's own Dynamic Island, macOS shows calls, music and timers itself. Turn this on and MacIsland stops drawing a second island: it keeps the panels, shelf, widgets and agent requests for when you hover or click.")
            }
            Section {
                Toggle(isOn: $settings.lockScreenNotch) { IconRow(title: "Padlock in the notch when you lock", symbol: "lock.fill", tint: .gray) }
                Toggle(isOn: $settings.lockScreenWidgets) { IconRow(title: "Show widgets on the Lock Screen", symbol: "lock.rectangle.stack.fill", tint: .indigo) }
                Picker("Place them", selection: $settings.lockScreenWidgetsAtTop) {
                    Text("Above your picture").tag(false)
                    Text("Under the clock").tag(true)
                }
                .disabled(!settings.lockScreenWidgets)
                HStack {
                    Text("See where they go").foregroundStyle(.secondary)
                    Spacer()
                    Button("Preview for 6 seconds") { NotificationCenter.default.post(name: .macislandPreviewLockScreen, object: nil) }
                }
            } header: {
                Text("Lock Screen")
            } footer: {
                Text("What's playing with its controls, battery, weather and your next event, while your Mac is locked. macOS has no public way to do this, so like Atoll and NotchNook it uses a private window-server feature; if a macOS update changes it, the widgets just won't appear.")
            }
            Section {
                adjustRow("Width", value: $settings.notchWidthAdjust, range: -40...40)
                adjustRow("Height", value: $settings.notchHeightAdjust, range: -12...12)
                Button("Reset to Detected Size") {
                    settings.notchWidthAdjust = 0
                    settings.notchHeightAdjust = 0
                }
            } header: {
                Text("Fine-tune")
            } footer: {
                Text("The notch size is read from macOS. If the black shape doesn't line up exactly with your camera housing, nudge it here.")
            }

            Section {
                Toggle("Draw a notch on displays without one", isOn: $settings.showVirtualNotch)
                Toggle("Show on every display", isOn: $settings.showOnAllDisplays)
            } header: {
                Text("Displays")
            } footer: {
                Text("On external displays and Macs without a notch, a slim notch sits flush with the menu bar. Turn it off to show only live activities and open on hover.")
            }
        }
        .formStyle(.grouped)
    }

    private func adjustRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: 1)
                    .frame(width: 220)
                Text("\(Int(value.wrappedValue)) pt")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}

// MARK: - Live Activities

struct ActivitiesPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var mirror: NotificationMirror
    @ViewState private var cliInstalled = CommandLineTool.isInstalled

    var body: some View {
        Form {
            Section {
                Toggle("Show two activities at once", isOn: $settings.twoActivities)
            } footer: {
                Text("Like the Dynamic Island: one activity sits beside the camera and a second shows as a small bubble.")
            }

            Section("System") {
                Toggle(isOn: $settings.volumeHUDEnabled) { IconRow(title: "Volume", symbol: "speaker.wave.2.fill", tint: .gray) }
                Toggle(isOn: $settings.brightnessHUDEnabled) { IconRow(title: "Brightness", symbol: "sun.max.fill", tint: .yellow) }
                Toggle(isOn: $settings.batteryActivityEnabled) { IconRow(title: "Charging, low battery and Low Power Mode", symbol: "battery.100percent.bolt", tint: .green) }
                Toggle(isOn: $settings.audioDeviceActivity) { IconRow(title: "AirPods, headphones and speakers", symbol: "airpods", tint: .blue) }
                Toggle(isOn: $settings.capsLockActivity) { IconRow(title: "Caps Lock", symbol: "capslock.fill", tint: .gray) }
                Toggle(isOn: $settings.inputSourceActivity) { IconRow(title: "Keyboard layout changes", symbol: "keyboard", tint: .gray) }
                Toggle(isOn: $settings.networkActivity) { IconRow(title: "Going offline and back online", symbol: "wifi", tint: .blue) }
                Toggle(isOn: $settings.privacyIndicators) { IconRow(title: "Camera and microphone in use", symbol: "video.fill", tint: .green) }
            }

            Section("Apps and files") {
                Toggle(isOn: $settings.mediaActivityEnabled) { IconRow(title: "Now playing", symbol: "music.note", tint: .pink) }
                Toggle(isOn: $settings.meetingActivityEnabled) { IconRow(title: "Meeting about to start", symbol: "calendar", tint: .red) }
                Toggle(isOn: $settings.screenshotActivity) { IconRow(title: "Screenshots and screen recordings", symbol: "camera.viewfinder", tint: .gray) }
                Toggle(isOn: $settings.downloadActivity) { IconRow(title: "Finished downloads", symbol: "arrow.down.circle.fill", tint: .blue) }
                Toggle(isOn: $settings.agentDoneNotices) { IconRow(title: "Claude Code and Codex finished", symbol: "checkmark.circle.fill", tint: .green) }
            }
            Section {
                Toggle(isOn: $settings.callActivity) { IconRow(title: "Calls and recordings", symbol: "phone.fill", tint: .green) }
                Toggle(isOn: $settings.downloadProgressActivity) { IconRow(title: "Download progress", symbol: "arrow.down.circle", tint: .blue) }
                Toggle(isOn: $settings.bluetoothActivity) { IconRow(title: "Keyboards, mice and controllers", symbol: "dot.radiowaves.left.and.right", tint: .blue) }
                Toggle(isOn: $settings.displayActivity) { IconRow(title: "Displays connecting", symbol: "display", tint: .indigo) }
                Toggle(isOn: $settings.unlockActivity) { IconRow(title: "Unlocking your Mac", symbol: "lock.open.fill", tint: .gray) }
                Toggle(isOn: $settings.trackChangePeek) { IconRow(title: "Peek when the song changes", symbol: "music.note", tint: .pink) }
                Toggle(isOn: $settings.mediaShowWhenPaused) { IconRow(title: "Keep showing music while paused", symbol: "pause.fill", tint: .pink) }
                Toggle(isOn: $settings.deviceBatteryAlerts) { IconRow(title: "Low battery on AirPods, mice and keyboards", symbol: "battery.25percent", tint: .red) }
                Toggle(isOn: $settings.externalActivities) { IconRow(title: "Activities from other apps and scripts", symbol: "bolt.fill", tint: .orange) }
                Toggle(isOn: $settings.airdropActivity) { IconRow(title: "Files arriving by AirDrop", symbol: "airplayaudio", tint: .blue) }
                Toggle(isOn: $settings.airDropRequests) { IconRow(title: "Accept or decline AirDrop in the notch", symbol: "dot.radiowaves.up.forward", tint: .blue) }
                Toggle(isOn: $settings.screenRecordingActivity) { IconRow(title: "Screen recording, with a running clock", symbol: "record.circle.fill", tint: .red) }
            } header: {
                Text("Other apps")
            } footer: {
                Text("Calls show for Zoom, Teams, FaceTime, Slack, Discord, WhatsApp, Meet in any browser and every other app using the microphone, with a running clock. Apps, scripts and Shortcuts can post their own activity: open macisland://activity?id=build&title=Building&progress=40, or send the same fields as JSON to the local API's /v1/activity.")
            }
            Section {
                HStack {
                    IconRow(title: cliInstalled ? "macisland command installed" : "macisland command", symbol: "terminal.fill", tint: .gray)
                    Spacer()
                    Button(cliInstalled ? "Reinstall" : "Install") { CommandLineTool.install { cliInstalled = $0 } }
                }
            } header: {
                Text("Command line")
            } footer: {
                Text("Put any long job in the notch with a running clock, then a done or failed banner: macisland run \"Build\" -- make. Or drive an activity yourself: macisland start render \"Exporting\" --progress 40, then macisland end render. Installs to /usr/local/bin; macOS asks for your password if that folder needs it.")
            }
            Section {
                Toggle(isOn: $settings.appNotifications) { IconRow(title: "Show notifications from every app", symbol: "bell.badge.fill", tint: .red) }
                HStack {
                    IconRow(title: mirror.hasAccess ? "Full Disk Access is on" : "Needs Full Disk Access", symbol: mirror.hasAccess ? "checkmark.shield.fill" : "lock.shield.fill", tint: mirror.hasAccess ? .green : .orange)
                    Spacer()
                    if !mirror.hasAccess {
                        Button("Open Privacy Settings") { mirror.openFullDiskAccessSettings() }
                    }
                }
                Toggle(isOn: $settings.lowBatteryActivity) { IconRow(title: "Battery level beside the camera when low", symbol: "battery.25percent", tint: .yellow) }
            } header: {
                Text("Notifications")
            } footer: {
                Text("WhatsApp, Messages, Mail, Slack and every other app's notifications appear in the notch, like the Dynamic Island. macOS keeps them in a private database, so MacIsland needs Full Disk Access to read it: add MacIsland in Privacy & Security › Full Disk Access. They are only read on this Mac, never sent anywhere.")
            }
            Section("While the notch is open") {
                Toggle(isOn: $settings.artworkGlow) { IconRow(title: "Glow in the album art's colour", symbol: "sparkles", tint: .purple) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Panels

struct PanelsPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                ForEach(orderedWidgets) { widget in
                    HStack(spacing: 10) {
                        Toggle(isOn: widgetBinding(widget)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Label(widget.title, systemImage: widget.symbol)
                                Text(widget.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let index = settings.homeWidgets.firstIndex(of: widget) {
                            Button { moveWidget(from: index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.borderless)
                                .disabled(index == 0)
                                .accessibilityLabel("Move \(widget.title) up")
                            Button { moveWidget(from: index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.borderless)
                                .disabled(index == settings.homeWidgets.count - 1)
                                .accessibilityLabel("Move \(widget.title) down")
                        }
                    }
                }
            } header: {
                Text("Home widgets, in order")
            } footer: {
                Text("Four or five fit best. Right-click a Shortcut in the notch to pin it to the Shortcuts widget.")
            }

            Section {
                ForEach(orderedTabs) { tab in
                    HStack {
                        Toggle(isOn: binding(for: tab)) {
                            Label(tab.title, systemImage: tab.symbol)
                        }
                        Spacer()
                        if let index = settings.tabs.firstIndex(of: tab) {
                            Button { move(from: index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.borderless)
                                .disabled(index == 0)
                                .accessibilityLabel("Move \(tab.title) up")
                            Button { move(from: index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.borderless)
                                .disabled(index == settings.tabs.count - 1)
                                .accessibilityLabel("Move \(tab.title) down")
                        }
                    }
                }
            } header: {
                Text("Panels, in order")
            } footer: {
                Text("At least one panel stays on.")
            }

            Section {
                Toggle("Open the panel that suits the app you're in", isOn: $settings.contextModesEnabled)
                ForEach($settings.contextRules) { $rule in
                    HStack {
                        Text(rule.appName).frame(width: 170, alignment: .leading)
                        Picker("Panel for \(rule.appName)", selection: $rule.tab) {
                            ForEach(NotchTab.choosable) { tab in Text(tab.title).tag(tab) }
                        }
                        .labelsHidden()
                        Spacer()
                        Button(role: .destructive) {
                            settings.contextRules.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(rule.appName)")
                    }
                }
                Button("Add App…", action: addApp)
            } header: {
                Text("Context modes")
            } footer: {
                Text("When the notch opens, it shows the panel set for the app in front.")
            }
        }
        .formStyle(.grouped)
    }

    private var orderedTabs: [NotchTab] {
        settings.tabs + NotchTab.choosable.filter { !settings.tabs.contains($0) }
    }

    private var orderedWidgets: [HomeWidget] {
        settings.homeWidgets + HomeWidget.allCases.filter { !settings.homeWidgets.contains($0) }
    }

    private func widgetBinding(_ widget: HomeWidget) -> Binding<Bool> {
        Binding(
            get: { settings.homeWidgets.contains(widget) },
            set: { on in
                if on { if !settings.homeWidgets.contains(widget) { settings.homeWidgets.append(widget) } }
                else { settings.homeWidgets.removeAll { $0 == widget } }
            }
        )
    }

    private func moveWidget(from index: Int, by offset: Int) {
        let target = index + offset
        guard settings.homeWidgets.indices.contains(target) else { return }
        settings.homeWidgets.swapAt(index, target)
    }

    private func binding(for tab: NotchTab) -> Binding<Bool> {
        Binding(
            get: { settings.tabs.contains(tab) },
            set: { enabled in
                if enabled {
                    if !settings.tabs.contains(tab) { settings.tabs.append(tab) }
                } else if settings.tabs.count > 1 {
                    settings.tabs.removeAll { $0 == tab }
                }
            }
        )
    }

    private func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard settings.tabs.indices.contains(target) else { return }
        settings.tabs.swapAt(index, target)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier
        else { return }
        guard !settings.contextRules.contains(where: { $0.bundleID == bundleID }) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        settings.contextRules.append(ContextRule(bundleID: bundleID, appName: name, tab: .media))
    }
}

// MARK: - Now Playing

struct MediaPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var media: MediaController

    var body: some View {
        Form {
            Section {
                Picker("Show media from", selection: $settings.mediaSource) {
                    ForEach(MediaSourcePreference.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Status") {
                    Text(media.bridgeActive ? "Reading Now Playing from every app" : "Music and Spotify only")
                        .foregroundStyle(media.bridgeActive ? .green : .secondary)
                }
            } footer: {
                Text("Any app that shows in Control Center's Now Playing works: Music, Spotify, Podcasts, Safari, Chrome, Arc, VLC, IINA and more.")
            }
            Section {
                Toggle(isOn: $settings.liveAudioLevels) { IconRow(title: "Move the wave with the music", symbol: "waveform", tint: .pink) }
                Toggle(isOn: $settings.waveUsesArtworkColor) { IconRow(title: "Colour the wave from the album art", symbol: "paintpalette.fill", tint: .purple) }
            } header: {
                Text("Music wave")
            } footer: {
                Text("The wave beside the camera follows the real loudness of what's playing, like Apple's. macOS asks once to let MacIsland capture system audio: it only measures the levels and never records or sends anything.")
            }
            Section {
                Toggle(isOn: $settings.lyricsEnabled) { IconRow(title: "Show synced lyrics", symbol: "quote.bubble.fill", tint: .orange) }
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Lyrics come from LRCLIB, a free, open lyrics library. Only the song's title, artist, album and length are sent to look them up. They show under the controls in Now Playing and in the Lyrics widget.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shelf and files

struct ShelfPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Stepper("Holds up to \(settings.shelfLimit) files", value: $settings.shelfLimit, in: 5...100, step: 5)
                Picker("Remove unpinned files after", selection: $settings.shelfExpiryHours) {
                    Text("Never").tag(0)
                    Text("1 hour").tag(1)
                    Text("1 day").tag(24)
                    Text("1 week").tag(168)
                }
            } header: {
                Text("Shelf")
            }

            Section {
                Toggle("Put new screenshots on the shelf", isOn: $settings.screenshotsToShelf)
                Toggle("Put finished downloads on the shelf", isOn: $settings.downloadsToShelf)
            } header: {
                Text("Automatic")
            }

            Section {
                Toggle("Keep clipboard history", isOn: $settings.clipboardEnabled)
            } header: {
                Text("Clipboard")
            } footer: {
                Text("The last 50 bits of text you copied, kept in memory only. Items password managers mark as private are skipped.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Agents

struct AgentsPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var agents: AgentServer
    @ViewState private var portText = ""
    @ViewState private var installMessage: String?
    @ViewState private var showToken = false
    @ViewState private var copied: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.cursorUsage) { IconRow(title: "Show Cursor's monthly usage", symbol: "cube.fill", tint: .gray) }
            } header: {
                Text("AI limits")
            } footer: {
                Text("Limits in the Agents panel come from each tool on this Mac: Codex's own logs, Claude Code's activity, and for Cursor, its saved sign-in, used only to ask cursor.com for your usage. Nothing is stored or sent anywhere else.")
            }
            Section {
                Toggle("Accept approval requests from agents on this Mac", isOn: $settings.agentServerEnabled)
                LabeledContent("Status") {
                    Text(statusText).foregroundStyle(agents.isListening ? .green : .secondary)
                }
                LabeledContent("Port") {
                    HStack {
                        TextField("Port", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                            .onSubmit(applyPort)
                        Button("Apply", action: applyPort)
                    }
                }
                Toggle("Open the notch when an agent asks", isOn: $settings.openOnAgentRequest)
                Stepper("Wait up to \(settings.agentTimeout) seconds for an answer", value: $settings.agentTimeout, in: 15...600, step: 15)
            } header: {
                Text("Approval server")
            }

            Section {
                HStack {
                    Button("Install Command-Line Tools") {
                        do {
                            let directory = try CLIInstaller.install()
                            installMessage = "Installed in \(abbreviatePath(directory.path))"
                        } catch {
                            installMessage = error.localizedDescription
                        }
                    }
                    if let installMessage {
                        Text(installMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
                code(CLIInstaller.askExample)
                code(CLIInstaller.notifyExample)
            } header: {
                Text("Command-line tools")
            } footer: {
                Text("Any script can ask for approval or post a notice to the notch.")
            }

            Section {
                code(CLIInstaller.claudeSettingsSnippet)
                Button(copied == "claude" ? "Copied" : "Copy") { copy(CLIInstaller.claudeSettingsSnippet, tag: "claude") }
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Add this to ~/.claude/settings.json. If the app isn't running, Claude Code asks in the terminal as usual.")
            }

            Section {
                code(CLIInstaller.codexConfigSnippet)
                Button(copied == "codex" ? "Copied" : "Copy") { copy(CLIInstaller.codexConfigSnippet, tag: "codex") }
            } header: {
                Text("Codex")
            } footer: {
                Text("Codex can't ask for approval through a hook yet, so you get a notice when a task finishes.")
            }

            Section {
                LabeledContent("Token") {
                    Text(showToken ? agents.token : String(repeating: "•", count: 20))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack {
                    Button(showToken ? "Hide" : "Show") { showToken.toggle() }
                    Button(copied == "token" ? "Copied" : "Copy") { copy(agents.token, tag: "token") }
                    Button("Regenerate") { agents.regenerateToken() }
                }
            } header: {
                Text("Security")
            } footer: {
                Text("The server only listens on this Mac, refuses requests from web pages, and every request must carry this token.")
            }
        }
        .formStyle(.grouped)
        .onAppear { portText = String(settings.agentPort) }
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
    }

    private var statusText: String {
        if !settings.agentServerEnabled { return "Off" }
        if agents.isListening { return "Listening on 127.0.0.1:\(settings.agentPort)" }
        return agents.lastError ?? "Starting…"
    }

    private func applyPort() {
        if let port = Int(portText.trimmingCharacters(in: .whitespaces)), (1024...65535).contains(port) {
            settings.agentPort = port
        } else {
            portText = String(settings.agentPort)
        }
    }

    private func copy(_ text: String, tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = tag
    }
}

// MARK: - Timers and Focus

struct TimersPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var focus: FocusTimer

    var body: some View {
        Form {
            Section {
                Stepper("Focus: \(settings.focusMinutes) minutes", value: $settings.focusMinutes, in: 5...180, step: 5)
                Stepper("Short break: \(settings.shortBreakMinutes) minutes", value: $settings.shortBreakMinutes, in: 1...30)
                Stepper("Long break: \(settings.longBreakMinutes) minutes", value: $settings.longBreakMinutes, in: 5...60, step: 5)
                Stepper("Long break after every \(settings.longBreakEvery) sessions", value: $settings.longBreakEvery, in: 2...8)
                Toggle("Start the next phase automatically", isOn: $settings.pomodoroAutoAdvance)
            } header: {
                Text("Pomodoro")
            }
            .disabled(focus.isActive)

            Section {
                TextField("When a focus session starts", text: $settings.focusStartShortcut, prompt: Text("Shortcut name, e.g. Focus On"))
                TextField("When a focus session ends", text: $settings.focusEndShortcut, prompt: Text("Shortcut name, e.g. Focus Off"))
            } header: {
                Text("Run Shortcuts")
            } footer: {
                Text("Make Shortcuts that turn a Focus mode on and off, then type their names here. Leave blank to skip.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Launcher

struct LauncherPane: View {
    @EnvironmentObject private var launch: LaunchStore
    @ViewState private var linkTitle = ""
    @ViewState private var linkURL = ""

    var body: some View {
        Form {
            Section("Apps") {
                ForEach(launch.apps) { app in
                    HStack {
                        Image(nsImage: launch.icon(for: app)).resizable().frame(width: 20, height: 20)
                        Text(app.name)
                        Spacer()
                        Button(role: .destructive) { launch.apps.removeAll { $0.id == app.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(app.name)")
                    }
                }
                Button("Add App…", action: addApp)
            }

            Section {
                if launch.availableShortcuts.isEmpty {
                    Text(launch.isLoadingShortcuts ? "Loading…" : "No Shortcuts found.").foregroundStyle(.secondary)
                }
                ForEach(launch.availableShortcuts, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { launch.pinnedShortcuts.contains(name) },
                        set: { _ in launch.togglePinned(shortcut: name) }
                    ))
                }
                Button("Reload Shortcuts") { launch.refreshShortcuts() }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Pinned Shortcuts show in the Launcher. With none pinned, it shows your first twelve.")
            }

            Section("Links") {
                ForEach(launch.links) { link in
                    HStack {
                        Text(link.title)
                        Text(link.url).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button(role: .destructive) { launch.links.removeAll { $0.id == link.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(link.title)")
                    }
                }
                HStack {
                    TextField("Name", text: $linkTitle).frame(width: 140)
                    TextField("Address", text: $linkURL)
                    Button("Add") {
                        let title = linkTitle.trimmingCharacters(in: .whitespaces)
                        let url = linkURL.trimmingCharacters(in: .whitespaces)
                        guard !url.isEmpty else { return }
                        launch.links.append(WebLink(title: title.isEmpty ? url : title, url: url))
                        linkTitle = ""
                        linkURL = ""
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { launch.addApp(at: $0) }
    }
}

// MARK: - About

struct AboutPane: View {
    @EnvironmentObject private var updater: Updater

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text(AppInfo.name).font(.system(size: 28, weight: .bold))
            Text(AppInfo.version).foregroundStyle(.secondary)
            Text("The notch, as a Dynamic Island for your Mac. Free and open source under the MIT License.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            Text("An independent project, not affiliated with Apple or any other notch app.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: 380)
            updateBox
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    /// Updates in place, like a regular app: settings and permissions stay.
    private var updateBox: some View {
        VStack(spacing: 8) {
            switch updater.state {
            case .idle, .upToDate:
                Label(updater.state == .upToDate ? "MacIsland is up to date" : "Updates install in place", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.secondary)
                Button("Check for Updates") { updater.check() }
            case .checking:
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            case .available(let commit):
                Label("A new version is ready (\(commit.prefix(7)))", systemImage: "arrow.down.circle.fill")
                Button("Update Now") { updater.update() }.buttonStyle(.borderedProminent)
                Text("It builds on this Mac in about a minute, then MacIsland reopens. Your settings and permissions stay.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            case .updating:
                ProgressView().controlSize(.small)
                Text("Updating… you can keep working; MacIsland reopens when it's done.").foregroundStyle(.secondary)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("Try Again") { updater.check() }
            }
            if let commit = updater.currentCommit {
                Text("Build \(commit.prefix(7))").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(maxWidth: 400)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(.top, 8)
    }
}

struct MeetingsPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var keyText = ""
    @ViewState private var hasKey = ClaudeClient.hasKey
    @ViewState private var saved = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.meetingAutoAnswer) { IconRow(title: "Answer their questions as they're asked", symbol: "sparkles", tint: .purple) }
                Toggle(isOn: $settings.meetingAutoStart) { IconRow(title: "Start notes when a call begins", symbol: "phone.fill", tint: .green) }
            } header: {
                Text("Meeting copilot")
            } footer: {
                Text("Your microphone is transcribed as “You” and the call’s audio as “Them”, on this Mac. No bot joins and no audio is kept. Recording laws differ by place: use “Let them know” in the Meeting tab to tell people you're taking notes.")
            }
            Section {
                if hasKey {
                    LabeledContent("Anthropic API key") {
                        HStack {
                            Text("Saved in your Keychain").foregroundStyle(.secondary)
                            Button("Remove") {
                                ClaudeClient.setKey(nil)
                                hasKey = false
                            }
                        }
                    }
                } else {
                    HStack {
                        SecureField("sk-ant-…", text: $keyText)
                            .textFieldStyle(.roundedBorder)
                        Button("Save") {
                            ClaudeClient.setKey(keyText)
                            keyText = ""
                            hasKey = ClaudeClient.hasKey
                            saved = hasKey
                        }
                        .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Link("Get a key at console.anthropic.com", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                }
            } header: {
                Text("Answers and notes")
            } footer: {
                Text("Answers, briefs and notes are written by Claude with your own key. Only text is sent: the transcript, your notes and your knowledge files, never audio. Without a key, transcripts and your notes are still saved.")
            }
            Section {
                Button("Open knowledge folder") { MeetingCopilot.prepareFolders(); NSWorkspace.shared.open(MeetingCopilot.knowledgeFolder) }
                Button("Open meeting notes") { MeetingCopilot.prepareFolders(); NSWorkspace.shared.open(MeetingCopilot.meetingsFolder) }
            } header: {
                Text("Files")
            } footer: {
                Text("Put .md or .txt files about your services, pricing, process and FAQs in the knowledge folder: the copilot answers from them. Notes are saved as Markdown in Documents › MacIsland › Meetings and become memory for your next meeting with the same people.")
            }
        }
        .formStyle(.grouped)
    }
}


struct PullRequestsPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var pulls: PullRequests
    @ViewState private var drafts: [PullRequests.Provider: String] = [:]

    var body: some View {
        Form {
            ForEach(PullRequests.Provider.allCases) { provider in
                Section {
                    if pulls.connected.contains(provider) {
                        LabeledContent("Token") {
                            HStack {
                                Text("Saved in your Keychain").foregroundStyle(.secondary)
                                Button("Remove") { pulls.setToken(nil, for: provider) }
                            }
                        }
                        if let error = pulls.errors[provider] {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                    } else {
                        HStack {
                            SecureField(provider == .bitbucket ? "username:app-password" : "Personal access token", text: Binding(
                                get: { drafts[provider] ?? "" },
                                set: { drafts[provider] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            Button("Save") {
                                pulls.setToken(drafts[provider], for: provider)
                                drafts[provider] = ""
                            }
                            .disabled((drafts[provider] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    if provider == .gitlab {
                        TextField("Server", text: $settings.gitLabHost)
                    }
                } header: {
                    Text(provider.title)
                } footer: {
                    Text(provider.tokenHint)
                }
            }
            Section {
                Toggle(isOn: $settings.codeAlerts) { IconRow(title: "Tell me when checks on my pull requests pass or fail", symbol: "checkmark.circle.fill", tint: .green) }
            } footer: {
                Text("MacIsland asks each service every three minutes, straight from this Mac. Tokens never leave it.")
            }
        }
    }
}

struct HealthPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.breakReminders) { IconRow(title: "Remind me to take a break", symbol: "figure.walk", tint: .green) }
                Stepper(value: $settings.breakEveryMinutes, in: 15...120, step: 5) {
                    LabeledContent("After sitting for", value: "\(settings.breakEveryMinutes) min")
                }
                .disabled(!settings.breakReminders)
                Stepper(value: $settings.waterGoal, in: 2...16) {
                    LabeledContent("Water goal", value: "\(settings.waterGoal) glasses")
                }
            } footer: {
                Text("Time at your Mac comes from when you last typed or touched the trackpad. Five minutes away counts as a break. It all stays on this Mac.")
            }
        }
    }
}
