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
                .environmentObject(services.agents)
                .environmentObject(services.focus)
                .environmentObject(services.launch)
            let controller = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: controller)
            window.title = "Notchcraft Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 660, height: 560))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView().tabItem { Label("General", systemImage: "gearshape") }
            PanelsSettingsView().tabItem { Label("Panels", systemImage: "square.grid.2x2") }
            AgentSettingsView().tabItem { Label("Agents", systemImage: "terminal") }
            FocusSettingsView().tabItem { Label("Timers", systemImage: "timer") }
            LauncherSettingsView().tabItem { Label("Launcher", systemImage: "square.stack.3d.up") }
            AboutView().tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 660, height: 560)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Opening") {
                Toggle("Open when the pointer touches the notch", isOn: $settings.openOnHover)
                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0...0.8, step: 0.05)
                            .frame(width: 200)
                        Text(String(format: "%.2f s", settings.hoverDelay))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
                LabeledContent("Keyboard shortcut", value: "⌥ Space")
            }
            Section("Appearance") {
                Picker("Open notch", selection: $settings.style) {
                    ForEach(NotchStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Size", selection: $settings.size) {
                    ForEach(NotchSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Swipe with two fingers to move between panels", isOn: $settings.swipeBetweenTabs)
            }
            Section("Displays") {
                Toggle("Draw a notch on displays that don't have one", isOn: $settings.showVirtualNotch)
                Toggle("Show Notchcraft on every display", isOn: $settings.showOnAllDisplays)
            }
            Section("General") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { enabled in
                        do {
                            try settings.setLaunchAtLogin(enabled)
                            loginError = nil
                        } catch {
                            loginError = "Couldn't change this: \(error.localizedDescription). Run Notchcraft from its .app bundle."
                        }
                    }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Haptic feedback when the notch opens", isOn: $settings.hapticsEnabled)
                Toggle("Keep clipboard history (in memory only)", isOn: $settings.clipboardEnabled)
                Stepper("Shelf holds up to \(settings.shelfLimit) files", value: $settings.shelfLimit, in: 5...100, step: 5)
                Picker("Remove unpinned shelf files after", selection: $settings.shelfExpiryHours) {
                    Text("Never").tag(0)
                    Text("1 hour").tag(1)
                    Text("1 day").tag(24)
                    Text("1 week").tag(168)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Panels

struct PanelsSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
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
                Toggle("Volume", isOn: $settings.volumeHUDEnabled)
                Toggle("Brightness", isOn: $settings.brightnessHUDEnabled)
                Toggle("Charging and low battery", isOn: $settings.batteryActivityEnabled)
                Toggle("Music playing", isOn: $settings.mediaActivityEnabled)
                Toggle("Meeting about to start", isOn: $settings.meetingActivityEnabled)
                Toggle("Agent finished a task", isOn: $settings.agentDoneNotices)
            } header: {
                Text("Live activities in the closed notch")
            } footer: {
                Text("Agent requests, timers and file drops always show.")
            }

            Section {
                Toggle("Open the panel that suits the app you're in", isOn: $settings.contextModesEnabled)
                ForEach($settings.contextRules) { $rule in
                    HStack {
                        Text(rule.appName).frame(width: 170, alignment: .leading)
                        Picker("Panel for \(rule.appName)", selection: $rule.tab) {
                            ForEach(NotchTab.allCases) { tab in Text(tab.title).tag(tab) }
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
                Button("Add app…", action: addApp)
            } header: {
                Text("Context modes")
            } footer: {
                Text("When the notch opens, it shows the panel set for the app in front.")
            }
        }
        .formStyle(.grouped)
    }

    private var orderedTabs: [NotchTab] {
        settings.tabs + NotchTab.allCases.filter { !settings.tabs.contains($0) }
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

// MARK: - Agents

struct AgentSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var agents: AgentServer
    @State private var portText = ""
    @State private var installMessage: String?
    @State private var showToken = false
    @State private var copied: String?

    var body: some View {
        Form {
            Section("Approval server") {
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
            }

            Section("Command-line tools") {
                Text("Installs notchcraft-ask and notchcraft-claude-hook in ~/.notchcraft/bin.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Install tools") {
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
                Text(CLIInstaller.askExample)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }

            Section("Claude Code") {
                Text("Add this to ~/.claude/settings.json. If Notchcraft isn't running, Claude Code asks in the terminal as usual.")
                    .foregroundStyle(.secondary)
                Text(CLIInstaller.claudeSettingsSnippet)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                Button(copied == "snippet" ? "Copied" : "Copy snippet") {
                    copy(CLIInstaller.claudeSettingsSnippet, tag: "snippet")
                }
            }

            Section("Codex") {
                Text("Codex can't ask for approval through a hook yet, so Notchcraft tells you when a Codex task finishes. Add this line to ~/.codex/config.toml:")
                    .foregroundStyle(.secondary)
                Text(CLIInstaller.codexConfigSnippet)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                Button(copied == "codex" ? "Copied" : "Copy line") { copy(CLIInstaller.codexConfigSnippet, tag: "codex") }
            }

            Section("Notices from any script") {
                Text(CLIInstaller.notifyExample)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                Text("Shows a short notice in the closed notch. Good for builds, deploys and long scripts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Security") {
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
                Text("Notchcraft only listens on 127.0.0.1, refuses requests from web pages, and every request must carry this token.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { portText = String(settings.agentPort) }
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

// MARK: - Focus

struct FocusSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var focus: FocusTimer

    var body: some View {
        Form {
            Section("Pomodoro") {
                Stepper("Focus: \(settings.focusMinutes) minutes", value: $settings.focusMinutes, in: 5...180, step: 5)
                Stepper("Short break: \(settings.shortBreakMinutes) minutes", value: $settings.shortBreakMinutes, in: 1...30)
                Stepper("Long break: \(settings.longBreakMinutes) minutes", value: $settings.longBreakMinutes, in: 5...60, step: 5)
                Stepper("Long break after every \(settings.longBreakEvery) sessions", value: $settings.longBreakEvery, in: 2...8)
                Toggle("Start the next phase automatically", isOn: $settings.pomodoroAutoAdvance)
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

struct LauncherSettingsView: View {
    @EnvironmentObject private var launch: LaunchStore
    @State private var linkTitle = ""
    @State private var linkURL = ""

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

struct AboutView: View {
    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "Version \(short) (\(build))"
        case let (short?, nil): return "Version \(short)"
        default: return "Development build"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Notchcraft").font(.system(size: 26, weight: .bold))
            Text(version).foregroundStyle(.secondary)
            Text("The top of your Mac, put to work. Free and open source under the MIT License.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
            Text("Notchcraft is an independent project and isn't affiliated with Apple or any other notch app.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
