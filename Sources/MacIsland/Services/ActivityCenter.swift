import AppKit
import CoreAudio
import IOBluetooth
import IOKit

/// A live activity from any app, like an iPhone Live Activity: calls, downloads, devices, or anything
/// an app, script or Shortcut posts through the local API (`/v1/activity`) or the `macisland://activity` link.
struct AppActivity: Identifiable, Equatable {
    enum Source: String { case call, download, external }

    let id: String
    var source: Source
    var bundleID: String?
    var title: String
    var subtitle: String?
    var symbol: String
    var tint: NoticeCenter.NoticeTint
    /// 0...1 for a progress ring; nil for none.
    var progress: Double?
    /// Shows a running clock from this date, like a call timer.
    var startedAt: Date?
    /// Shows a countdown to this date.
    var endsAt: Date?
    /// Short text for the right of the camera, when there is no clock or ring.
    var trailing: String?
    var url: URL?
    var priority: Int
    var updatedAt = Date()

    static func == (a: AppActivity, b: AppActivity) -> Bool {
        a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.progress == b.progress
            && a.trailing == b.trailing && a.symbol == b.symbol && a.startedAt == b.startedAt && a.endsAt == b.endsAt
    }

    var appIcon: NSImage? {
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var appName: String? { bundleID.flatMap(ActivityCenter.appName) }
}

/// Collects live activities from every source and keeps them fresh.
@MainActor
final class ActivityCenter: ObservableObject {
    @Published private(set) var activities: [AppActivity] = []
    /// Ticks once a second so call clocks and countdowns redraw.
    @Published private(set) var tick = Date()

    var onNotice: ((String, String?, String, NoticeCenter.NoticeTint, NoticeCenter.Style, NSImage?) -> Void)?
    /// Meeting mode: the next calendar event as short text ("Design review in 12m"), shown under a call.
    var nextEventText: (() -> String?)?

    private let settings: SettingsStore
    private var timer: Timer?
    private var callStarts: [String: Date] = [:]
    private var downloadSamples: [String: (bytes: Int64, at: Date)] = [:]
    /// A Bluetooth device connecting: name, symbol, battery when known.
    var onDevice: ((String, String, Int?) -> Void)?
    private var bluetooth: BluetoothWatcher?
    private var btLastDisconnect: [String: Date] = [:]
    private var btLastShown: [String: Date] = [:]
    private var screenCount = NSScreen.screens.count
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let startedAt = Date()

    init(settings: SettingsStore) {
        self.settings = settings
    }

    var top: AppActivity? {
        activities.max { a, b in a.priority == b.priority ? a.updatedAt < b.updatedAt : a.priority < b.priority }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }

        let bt = BluetoothWatcher()
        bt.onChange = { [weak self] name, connected, kind, battery in
            MainActor.assumeIsolated { self?.bluetoothChanged(name: name, connected: connected, kind: kind, battery: battery) }
        }
        bt.start()
        bluetooth = bt

        let screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        observers.append((NotificationCenter.default, screens))

        let distributed = DistributedNotificationCenter.default()
        let unlock = distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.unlockActivity else { return }
                if self.settings.lockSound { NSSound(named: "Pop")?.play() }
                // The padlock island shows unlocking; the old "Unlocked" alert only stands in when it's off.
                if !self.settings.lockScreenNotch {
                    self.onNotice?("Unlocked", nil, "lock.open.fill", .white, .compact, nil)
                }
            }
        }
        observers.append((distributed, unlock))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        bluetooth?.stop()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }

    // MARK: Public API

    func upsert(_ activity: AppActivity) {
        var activity = activity
        activity.updatedAt = Date()
        if let index = activities.firstIndex(where: { $0.id == activity.id }) {
            if activities[index] != activity { activities[index] = activity }
        } else {
            activities.append(activity)
        }
    }

    func end(_ id: String) {
        activities.removeAll { $0.id == id }
    }

    /// Builds an activity from the API's JSON or a `macisland://activity` link's query items.
    func apply(_ fields: [String: Any]) -> String? {
        guard let id = (fields["id"] as? String).map({ String($0.prefix(64)) }), !id.isEmpty else { return "id is required" }
        let key = "ext." + id
        if fields["end"] as? Bool == true || (fields["end"] as? String) == "1" || (fields["end"] as? String) == "true" {
            end(key)
            return nil
        }
        guard let title = (fields["title"] as? String).map({ String($0.prefix(60)) }), !title.isEmpty else { return "title is required" }
        func number(_ name: String) -> Double? {
            if let value = fields[name] as? Double { return value }
            if let value = fields[name] as? Int { return Double(value) }
            if let value = fields[name] as? String { return Double(value) }
            return nil
        }
        let existing = activities.first { $0.id == key }
        var progress = number("progress")
        if let p = progress { progress = p > 1 ? min(p / 100, 1) : max(p, 0) }
        let tint = (fields["tint"] as? String).flatMap(NoticeCenter.NoticeTint.init(rawValue:)) ?? .accent
        var endsAt: Date?
        if let seconds = number("countdown"), seconds > 0 { endsAt = Date().addingTimeInterval(seconds) }
        let elapsed = fields["elapsed"] as? Bool == true || (fields["elapsed"] as? String) == "1" || (fields["elapsed"] as? String) == "true"
        upsert(AppActivity(
            id: key,
            source: .external,
            bundleID: fields["app"] as? String,
            title: title,
            subtitle: (fields["subtitle"] as? String).map { String($0.prefix(80)) },
            symbol: fields["symbol"] as? String ?? "bolt.fill",
            tint: tint,
            progress: progress,
            startedAt: elapsed ? (existing?.startedAt ?? Date()) : nil,
            endsAt: endsAt ?? existing?.endsAt,
            trailing: (fields["trailing"] as? String).map { String($0.prefix(12)) },
            url: (fields["url"] as? String).flatMap(URL.init(string:)),
            priority: 50
        ))
        if progress == 1 {
            let ending = key
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(3))
                self?.end(ending)
            }
        }
        return nil
    }

    // MARK: Polling

    private func poll() {
        tick = Date()
        activities.removeAll { activity in
            if let ends = activity.endsAt, ends < Date().addingTimeInterval(-3) { return true }
            // External activities that stop updating fade away after ten minutes.
            return activity.source == .external && activity.id != "screen-recording" && activity.id != "dictation" && activity.updatedAt < Date().addingTimeInterval(-600)
        }
        if settings.callActivity { pollCalls() } else { activities.removeAll { $0.source == .call } }
        if settings.downloadProgressActivity { pollDownloads() } else { activities.removeAll { $0.source == .download } }
        if settings.airdropActivity { pollAirDrop() }
        if settings.screenRecordingActivity { pollScreenRecording() } else { end("screen-recording") }
    }

    // MARK: AirDrop

    private var knownDownloads: Set<String>?

    /// Files that arrive in Downloads from AirDrop carry a quarantine tag written by sharingd.
    /// They get a banner with the file's icon; a click opens Quick Look from the notch's shelf.
    private func pollAirDrop() {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        defer { knownDownloads = names }
        guard let known = knownDownloads else { return }
        for name in names.subtracting(known) where Self.partialDownload(name) == nil && !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            guard Self.isFromAirDrop(url) else { continue }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            onNotice?("AirDrop", name, "airplayaudio", .blue, .banner, icon)
            onAirDropFile?(url)
        }
    }

    var onAirDropFile: ((URL) -> Void)?

    static func isFromAirDrop(_ url: URL) -> Bool {
        let size = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)
        guard size > 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, "com.apple.quarantine", &buffer, size, 0, 0) > 0,
              let value = String(bytes: buffer, encoding: .utf8) else { return false }
        return value.localizedCaseInsensitiveContains("sharingd") || value.localizedCaseInsensitiveContains("AirDrop")
    }

    // MARK: Screen recording

    private var recordingStarted: Date?

    /// macOS's own screen recording (⇧⌘5 or Screenshot) shows a stop button in the menu bar, a status-level
    /// window owned by screencaptureui. Window owners are readable without Screen Recording permission.
    private func pollScreenRecording() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        let recording = list.contains { window in
            (window[kCGWindowOwnerName as String] as? String) == "screencaptureui"
                && (window[kCGWindowLayer as String] as? Int).map { $0 >= Int(CGWindowLevelForKey(.statusWindow)) && $0 < Int(CGWindowLevelForKey(.popUpMenuWindow)) } == true
        }
        if recording {
            if recordingStarted == nil { recordingStarted = Date() }
            // A moment of grace so taking a screenshot never looks like a recording.
            guard let started = recordingStarted, Date().timeIntervalSince(started) > 1.5 else { return }
            upsert(AppActivity(id: "screen-recording", source: .external, bundleID: nil, title: "Recording", subtitle: "Screen recording",
                               symbol: "record.circle.fill", tint: .red, startedAt: started, priority: 92))
        } else {
            recordingStarted = nil
            end("screen-recording")
        }
    }

    /// Apps that are using the microphone, from Core Audio's per-process list (macOS 14.2 and later).
    /// Only real apps count, and only after three seconds of steady use, so system sounds,
    /// screenshots, dictation and Siri never look like a call.
    private func pollCalls() {
        let now = Date()
        let users = Self.microphoneApps().filter { bundle in
            bundle != Bundle.main.bundleIdentifier && Self.isCallCandidate(bundle)
        }
        let current = Set(users)
        for bundle in current where callStarts[bundle] == nil { callStarts[bundle] = now }
        for bundle in callStarts.keys where !current.contains(bundle) { callStarts.removeValue(forKey: bundle) }

        let steady = users.filter { bundle in
            guard let started = callStarts[bundle] else { return false }
            return now.timeIntervalSince(started) >= 3
        }
        activities.removeAll { $0.source == .call && !steady.contains(String($0.id.dropFirst(5))) }
        for bundle in steady {
            let known = Self.callApps[bundle]
            let isBrowser = Self.browsers.contains(bundle)
            upsert(AppActivity(
                id: "call." + bundle,
                source: .call,
                bundleID: bundle,
                title: known ?? Self.appName(bundle) ?? "Microphone",
                subtitle: callSubtitle(known: known != nil, browser: isBrowser),
                symbol: "phone.fill",
                tint: .mint,
                startedAt: callStarts[bundle],
                priority: known != nil || isBrowser ? 90 : 40
            ))
        }
    }

    private func callSubtitle(known: Bool, browser: Bool) -> String {
        let base = known ? "On a call" : (browser ? "Call in the browser" : "Using the microphone")
        guard known || browser, settings.callShowsNextEvent, let next = nextEventText?() else { return base }
        return "\(base) · Next: \(next)"
    }

    /// A process that opens the microphone counts only if it's an app the person can see:
    /// a known call app, a browser, or an installed app that isn't part of macOS.
    static func isCallCandidate(_ bundle: String) -> Bool {
        if callApps[bundle] != nil || browsers.contains(bundle) { return true }
        if ignoredAudioClients.contains(bundle) || bundle.hasPrefix("com.apple.") { return false }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
        return url.pathExtension == "app" && !url.path.hasPrefix("/System/")
    }

    /// In-progress downloads in the Downloads folder: Safari, Chrome, Edge, Arc, Brave, Firefox and others.
    private func pollDownloads() {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var live: Set<String> = []
        for name in names {
            guard let (base, bundle) = Self.partialDownload(name) else { continue }
            let url = folder.appendingPathComponent(name)
            var bytes: Int64 = 0
            var total: Int64?
            if name.hasSuffix(".download") {
                let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
                bytes = (info?["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? Self.size(of: url)
                total = (info?["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
            } else {
                bytes = Self.size(of: url)
            }
            let key = "download." + name
            live.insert(key)
            let now = Date()
            var speed: Double?
            if let sample = downloadSamples[key], now.timeIntervalSince(sample.at) > 0.5 {
                speed = Double(bytes - sample.bytes) / now.timeIntervalSince(sample.at)
            }
            downloadSamples[key] = (bytes, now)
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            var detail = formatter.string(fromByteCount: bytes)
            if let total, total > 0 { detail += " of " + formatter.string(fromByteCount: total) }
            if let speed, speed > 0 { detail += " · " + formatter.string(fromByteCount: Int64(speed)) + "/s" }
            upsert(AppActivity(
                id: key,
                source: .download,
                bundleID: bundle,
                title: base,
                subtitle: detail,
                symbol: "arrow.down.circle.fill",
                tint: .blue,
                progress: total.map { $0 > 0 ? min(Double(bytes) / Double($0), 1) : 0 },
                trailing: total == nil ? formatter.string(fromByteCount: bytes) : nil,
                url: folder,
                priority: 60
            ))
        }
        activities.removeAll { $0.source == .download && !live.contains($0.id) }
        downloadSamples = downloadSamples.filter { live.contains($0.key) }
    }

    private func bluetoothChanged(name: String, connected: Bool, kind: BluetoothWatcher.Kind, battery: Int?) {
        guard settings.bluetoothActivity, Date().timeIntervalSince(startedAt) > 3 else { return }
        // Phones, watches and unnamed devices reconnect quietly every few minutes for Handoff and the
        // like, so they never get one. Headphones may also come from the audio-output change; the
        // connection island shows each device once either way.
        if kind == .phone || kind == .other { return }
        let lowered = name.lowercased()
        if name.isEmpty || lowered == "bluetooth device" || lowered.contains("watch") || lowered.contains("iphone") || lowered.contains("ipad") { return }
        // Only announce a device that was away for at least two minutes, so flaky links stay quiet.
        let now = Date()
        if connected {
            if let left = btLastDisconnect[name], now.timeIntervalSince(left) < 120 { return }
            if let shown = btLastShown[name], now.timeIntervalSince(shown) < 600 { return }
            btLastShown[name] = now
        } else {
            btLastDisconnect[name] = now
            return
        }
        let symbol = DeviceBatteries.Device(name: name, kind: kind == .audio ? "headphones" : "\(kind)").symbol
        onDevice?(name, symbol, battery)
    }

    private func screensChanged() {
        let count = NSScreen.screens.count
        defer { screenCount = count }
        guard settings.displayActivity, count != screenCount, Date().timeIntervalSince(startedAt) > 3 else { return }
        if count > screenCount {
            let name = NSScreen.screens.last?.localizedName ?? "Display"
            onNotice?(name, "Display connected", "display", .blue, .banner, nil)
        } else {
            onNotice?("Display disconnected", nil, "display", .white, .compact, nil)
        }
    }

    // MARK: Helpers

    static let callApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Teams",
        "com.microsoft.teams": "Teams",
        "com.apple.FaceTime": "FaceTime",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.hnc.Discord": "Discord",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "desktop.WhatsApp": "WhatsApp",
        "com.skype.skype": "Skype",
        "ru.keepcoder.Telegram": "Telegram",
        "org.telegram.desktop": "Telegram",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
        "com.google.meet": "Google Meet",
        "com.apple.VoiceMemos": "Voice Memos",
        "com.apple.QuickTimePlayerX": "QuickTime",
        "com.loom.desktop": "Loom",
        "com.obsproject.obs-studio": "OBS",
        "com.granola.app": "Granola",
        "com.openai.chat": "ChatGPT",
        "com.anthropic.claudefordesktop": "Claude",
    ]

    static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    /// System processes that open the microphone without the person being on a call.
    static let ignoredAudioClients: Set<String> = [
        "com.apple.SiriNCService", "com.apple.siri", "com.apple.assistantd", "com.apple.corespeechd",
        "com.apple.dictation", "com.apple.controlcenter", "com.apple.coreaudiod", "com.apple.audio.SandboxHelper",
    ]

    nonisolated static func appName(_ bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func partialDownload(_ name: String) -> (String, String?)? {
        let suffixes: [(String, String?)] = [
            (".crdownload", "com.google.Chrome"), (".download", "com.apple.Safari"), (".part", "org.mozilla.firefox"),
            (".opdownload", "com.operasoftware.Opera"), (".partial", "com.microsoft.edgemac"),
        ]
        for (suffix, bundle) in suffixes where name.hasSuffix(suffix) && !name.hasPrefix(".") {
            var base = String(name.dropLast(suffix.count))
            if base.hasPrefix("Unconfirmed ") { base = "Download" }
            if suffix == ".crdownload", let running = NSWorkspace.shared.runningApplications.first(where: {
                ["company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"].contains($0.bundleIdentifier ?? "")
            }), NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.google.Chrome" }) == nil {
                return (base, running.bundleIdentifier)
            }
            return (base, bundle)
        }
        return nil
    }

    static func size(of url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in enumerator {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    /// Bundle identifiers of every process with live microphone input.
    static func microphoneApps() -> [String] {
        guard #available(macOS 14.2, *) else { return [] }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }

        var result: [String] = []
        for id in ids {
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(id, &runningAddress, 0, nil, &runningSize, &running) == noErr, running != 0 else { continue }
            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var bundleRef: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let status = withUnsafeMutablePointer(to: &bundleRef) { pointer in
                AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &bundleSize, pointer)
            }
            guard status == noErr, let bundle = bundleRef?.takeRetainedValue() as String?, !bundle.isEmpty else { continue }
            // Helper processes (e.g. "com.google.Chrome.helper") count as their app.
            let app = callApps.keys.first { bundle.hasPrefix($0) } ?? browsers.first { bundle.hasPrefix($0) } ?? bundle
            if !result.contains(app) { result.append(app) }
        }
        return result
    }
}

/// Bluetooth connects and disconnects for keyboards, mice, trackpads, game controllers and the like.
final class BluetoothWatcher: NSObject {
    enum Kind { case audio, keyboard, mouse, trackpad, gamepad, phone, other }

    var onChange: ((String, Bool, Kind, Int?) -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnects: [IOBluetoothUserNotification] = []

    func start() {
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    func stop() {
        connectNotification?.unregister()
        disconnects.forEach { $0.unregister() }
        disconnects.removeAll()
    }

    @objc private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        if let token = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) {
            disconnects.append(token)
        }
        // The name and battery level arrive a moment after the link comes up, so read them then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            let name = device.name ?? ""
            guard !name.isEmpty else { return }
            self?.onChange?(name, true, Self.kind(of: device), Self.battery(named: name))
        }
    }

    @objc private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        notification.unregister()
        disconnects.removeAll { $0 === notification }
        onChange?(device.name ?? "", false, Self.kind(of: device), nil)
    }

    static func kind(of device: IOBluetoothDevice) -> Kind {
        let major = device.deviceClassMajor
        let minor = device.deviceClassMinor
        let name = (device.name ?? "").lowercased()
        if major == 0x04 { return .audio }
        if major == 0x02 { return .phone }
        if name.contains("trackpad") { return .trackpad }
        if major == 0x05 {
            if minor & 0x10 != 0 { return .keyboard }
            if minor & 0x20 != 0 { return .mouse }
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return .gamepad }
        }
        if name.contains("keyboard") { return .keyboard }
        if name.contains("mouse") { return .mouse }
        if name.contains("controller") { return .gamepad }
        return .other
    }

    /// Battery for Apple keyboards, mice and trackpads, which report it through IOKit.
    static func battery(named name: String) -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        var match: Int?
        while service != 0 {
            let product = IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            let percent = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
            if let percent, let product, product == name || name.contains(product) || product.contains(name) { match = percent }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return match
    }
}
