import AVFoundation
import AppKit
import CoreLocation
import EventKit
import SwiftUI

// MARK: - Behavior

struct BehaviorPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.openOnHover) { IconRow(title: "Open when the pointer reaches the notch", symbol: "cursorarrow.rays", tint: .blue) }
                LabeledContent {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0...0.8, step: 0.05).frame(width: 180)
                        Text(String(format: "%.2f s", settings.hoverDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                } label: { IconRow(title: "Wait before opening", symbol: "timer", tint: .orange) }
                LabeledContent {
                    HStack {
                        Slider(value: $settings.closeDelay, in: 0.05...1.5, step: 0.05).frame(width: 180)
                        Text(String(format: "%.2f s", settings.closeDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                } label: { IconRow(title: "Wait before closing", symbol: "timer", tint: .purple) }
                Toggle(isOn: $settings.keepOpenWhileTyping) { IconRow(title: "Stay open while you type in it", symbol: "keyboard", tint: .gray) }
                Toggle(isOn: $settings.hideMenuBarWhileOpen) { IconRow(title: "Hide the menu bar while the notch is open", symbol: "menubar.rectangle", tint: .indigo) }
            } header: {
                Text("Opening and closing")
            } footer: {
                Text("A short wait before opening stops the notch popping open when you only pass the pointer by. A longer wait before closing gives you time to move between widgets.")
            }

            Section("Feel") {
                Toggle(isOn: $settings.hapticsEnabled) { IconRow(title: "Haptic feedback on the trackpad", symbol: "hand.tap.fill", tint: .pink) }
                Toggle(isOn: $settings.swipeBetweenTabs) { IconRow(title: "Swipe with two fingers to change panels", symbol: "hand.draw.fill", tint: .indigo) }
                Toggle(isOn: $settings.widgetDividers) { IconRow(title: "Hairlines between Home widgets", symbol: "rectangle.split.3x1", tint: .gray) }
                Toggle(isOn: $settings.lockSound) { IconRow(title: "Sound when you unlock", symbol: "speaker.wave.2.fill", tint: .green) }
            }

            Section("Clipboard") {
                Toggle(isOn: $settings.clipboardEnabled) { IconRow(title: "Keep clipboard history", symbol: "doc.on.clipboard.fill", tint: .blue) }
                Toggle(isOn: $settings.openOnCopy) { IconRow(title: "Peek in the notch when you copy", symbol: "doc.on.doc.fill", tint: .teal) }
                    .disabled(!settings.clipboardEnabled)
            }

            Section("Downloads") {
                Toggle(isOn: $settings.downloadProgressActivity) { IconRow(title: "Show downloads in progress", symbol: "arrow.down.circle", tint: .blue) }
                Toggle(isOn: $settings.downloadActivity) { IconRow(title: "Card when a download finishes", symbol: "checkmark.circle.fill", tint: .green) }
                Toggle(isOn: $settings.showDownloadInFinder) { IconRow(title: "Click the card to show the file in Finder", symbol: "folder.fill", tint: .blue) }
                Toggle(isOn: $settings.downloadsToShelf) { IconRow(title: "Put finished downloads on the Shelf", symbol: "tray.full.fill", tint: .orange) }
            }

            Section("Coding agents") {
                Toggle(isOn: $settings.agentSound) { IconRow(title: "Play a sound when an agent needs you", symbol: "bell.fill", tint: .orange) }
                Toggle(isOn: $settings.agentDoneNotices) { IconRow(title: "Banner when a task finishes", symbol: "checkmark.seal.fill", tint: .green) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Notifications

/// Which apps can show their notifications in the notch.
struct NotificationsPane: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var mirror: NotificationMirror
    @EnvironmentObject private var notices: NoticeCenter
    @ViewState private var apps: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.appNotifications) { IconRow(title: "Show every app's notifications in the notch", symbol: "bell.badge.fill", tint: .red) }
                HStack {
                    IconRow(title: mirror.hasAccess ? "Full Disk Access is on" : "Full Disk Access is needed", symbol: mirror.hasAccess ? "checkmark.shield.fill" : "lock.shield.fill", tint: mirror.hasAccess ? .green : .orange)
                    Spacer()
                    if !mirror.hasAccess {
                        Button("Open Privacy Settings") { mirror.openFullDiskAccessSettings() }
                    }
                }
                HStack {
                    IconRow(title: "Preview", symbol: "eye.fill", tint: .blue)
                    Spacer()
                    Button("Show a sample") { mirror.showSample() }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("Messages from WhatsApp, Messages, Mail, Slack and every other app grow the notch into a banner with the app's icon. Click one to open the app. macOS keeps notifications in a private database, so this needs Full Disk Access. They're read on this Mac only and never sent anywhere.")
            }

            Section {
                Toggle(isOn: $settings.quietDuringCalls) { IconRow(title: "Hold notifications during calls", symbol: "phone.fill", tint: .green) }
                Toggle(isOn: $settings.quietDuringFocus) { IconRow(title: "Hold notifications during a focus session", symbol: "moon.fill", tint: .indigo) }
                Toggle(isOn: $settings.quietInFullScreen) { IconRow(title: "Hold notifications while an app is full screen", symbol: "arrow.up.left.and.arrow.down.right", tint: .blue) }
                Toggle(isOn: $settings.quietSummary) { IconRow(title: "Show a summary when quiet time ends", symbol: "bell.badge.fill", tint: .orange) }
                Toggle(isOn: $settings.callShowsNextEvent) { IconRow(title: "Show the next event during a call", symbol: "calendar", tint: .red) }
                if let reason = notices.quietReason {
                    HStack {
                        IconRow(title: "Quiet now: \(reason)", symbol: "hourglass", tint: .gray)
                        Spacer()
                        Text(notices.held.isEmpty ? "Nothing held" : "\(notices.held.count) held").foregroundStyle(.secondary)
                        if !notices.held.isEmpty { Button("Show now") { notices.releaseHeld() } }
                    }
                }
            } header: {
                Text("Quiet time")
            } footer: {
                Text("Other apps' notifications wait while you're on a call, in a focus session or watching something full screen, then show as one summary. Alerts from your Mac, such as low battery and timers, always show. The same alert twice in a few seconds is shown once, and alerts take turns instead of covering each other.")
            }

            Section {
                if apps.isEmpty {
                    Text("Apps appear here once they've sent a notification.").foregroundStyle(.secondary)
                }
                ForEach(apps, id: \.self) { bundle in
                    Toggle(isOn: Binding(
                        get: { !settings.mutedNotificationApps.contains(bundle) },
                        set: { on in
                            if on { settings.mutedNotificationApps.removeAll { $0 == bundle } }
                            else if !settings.mutedNotificationApps.contains(bundle) { settings.mutedNotificationApps.append(bundle) }
                        }
                    )) {
                        HStack(spacing: 8) {
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                            }
                            Text(ActivityCenter.appName(bundle) ?? bundle)
                        }
                    }
                }
            } header: {
                Text("Apps")
            } footer: {
                Text("Turn an app off to keep its notifications out of the notch. They still appear in Notification Center as usual.")
            }
        }
        .formStyle(.grouped)
        .task { apps = await mirror.knownApps() }
    }
}

// MARK: - Keyboard shortcuts

struct ShortcutsPane: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                LabeledContent { KeyCaps(keys: ["⌥", "Space"]) } label: { IconRow(title: "Open or close the notch", symbol: "macbook", tint: .blue) }
            } header: {
                Text("Notch")
            }
            Section {
                Toggle(isOn: $settings.dictationEnabled) { IconRow(title: "Dictate anywhere", symbol: "mic.fill", tint: .red) }
                LabeledContent { KeyCaps(keys: ["⌥", "⇧", "Space"]) } label: { Text("Start, then stop and type it").foregroundStyle(.secondary) }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Press once and speak; the notch shows what it hears. Press again and the text is typed into the app you were using. To type it for you, MacIsland needs Accessibility; without it, the text is copied for you to paste.")
            }
            Section {
                Toggle(isOn: $settings.windowHotkeys) { IconRow(title: "Arrange windows with ⌃⌥", symbol: "rectangle.split.2x1.fill", tint: .blue) }
                LabeledContent { KeyCaps(keys: ["⌃", "⌥", "← →"]) } label: { Text("Left or right half") }
                LabeledContent { KeyCaps(keys: ["⌃", "⌥", "↑ ↓"]) } label: { Text("Top or bottom half") }
                LabeledContent { KeyCaps(keys: ["⌃", "⌥", "↩"]) } label: { Text("Maximize") }
                LabeledContent { KeyCaps(keys: ["⌃", "⌥", "C"]) } label: { Text("Center") }
                LabeledContent { KeyCaps(keys: ["⌃", "⌥", "D F G"]) } label: { Text("Left, middle or right third") }
                if !WindowManager.isTrusted {
                    Button("Allow Accessibility") { WindowManager.askForPermission() }
                }
            } header: {
                Text("Windows")
            } footer: {
                Text("Moving windows uses Accessibility, like every window manager. Every layout is also in the Commands panel, with Next Display.")
            }
            Section {
                Toggle(isOn: $settings.tabShortcuts) { IconRow(title: "Jump to a panel with ⌃⌘ and its number", symbol: "command", tint: .gray) }
                ForEach(Array(settings.tabs.prefix(9).enumerated()), id: \.element) { index, tab in
                    LabeledContent { KeyCaps(keys: ["⌃", "⌘", "\(index + 1)"]) } label: {
                        Label(tab.title, systemImage: tab.symbol)
                    }
                    .opacity(settings.tabShortcuts ? 1 : 0.45)
                }
            } header: {
                Text("Panels")
            } footer: {
                Text("Numbers follow the order in Panels & Widgets. If another app already uses one of these keys, that app keeps it.")
            }
            Section("In the open notch") {
                LabeledContent { KeyCaps(keys: ["Esc"]) } label: { Text("Close") }
                LabeledContent { Text("Two-finger swipe").foregroundStyle(.secondary) } label: { Text("Next or previous panel") }
                LabeledContent { Text("Right-click").foregroundStyle(.secondary) } label: { Text("Customize Widgets, Settings, Quit") }
            }
        }
        .formStyle(.grouped)
    }
}

struct KeyCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
            }
        }
    }
}

// MARK: - Permissions

/// Everything MacIsland can ask macOS for, what it's used for, and whether it's on.
struct PermissionsPane: View {
    @EnvironmentObject private var mirror: NotificationMirror
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var reminders: RemindersStore
    @EnvironmentObject private var weather: WeatherService
    @ViewState private var refresh = 0

    var body: some View {
        Form {
            Section {
                row("Accessibility", "Lets the volume and brightness keys show in the notch instead of the system HUD.", "accessibility", .blue,
                    AXIsProcessTrusted(), "Privacy_Accessibility")
                row("Full Disk Access", "Reads every app's notifications so they can appear in the notch.", "externaldrive.fill", .gray,
                    mirror.hasAccess, "Privacy_AllFiles")
            } header: {
                Text("Recommended")
            } footer: {
                Text("These make the notch feel built in. Everything else is only needed for the feature beside it.")
            }

            Section("Features") {
                row("Calendar", "Your next event and the Join button.", "calendar", .red,
                    calendar.hasAccess, "Privacy_Calendars", request: { calendar.requestAccess() })
                row("Reminders", "Tick off and add reminders from the notch.", "checklist", .orange,
                    reminders.hasAccess, "Privacy_Reminders", request: { reminders.requestAccess() })
                row("Camera", "The Mirror panel. The camera only turns on while Mirror is open.", "camera.fill", .gray,
                    AVCaptureDevice.authorizationStatus(for: .video) == .authorized, "Privacy_Camera",
                    request: { AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { refresh += 1 } } })
                row("Microphone", "Only used to tell when you're on a call.", "mic.fill", .orange,
                    AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "Privacy_Microphone",
                    request: { AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { refresh += 1 } } })
                row("Location", "Weather where you are. Without it, weather uses your approximate city.", "location.fill", .blue,
                    [.authorizedAlways, .authorized].contains(CLLocationManager().authorizationStatus), "Privacy_LocationServices",
                    request: { weather.requestPermission() })
                row("Bluetooth", "Names and battery levels of keyboards, mice and headphones.", "dot.radiowaves.left.and.right", .blue,
                    true, "Privacy_Bluetooth")
                row("Automation", "Artwork and controls for Music and Spotify when other sources aren't available.", "gearshape.2.fill", .purple,
                    nil, "Privacy_Automation")
            }
        }
        .formStyle(.grouped)
        .id(refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, _ tint: Color, _ granted: Bool?, _ anchor: String, request: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            SettingsIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted == true {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
            } else {
                Button(granted == nil ? "Review" : "Allow") {
                    if let request, granted == false {
                        request()
                    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}
