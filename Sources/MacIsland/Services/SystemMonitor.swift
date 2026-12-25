import AppKit
import AudioToolbox
import Combine
import CoreAudio
import IOKit.ps

/// Volume, brightness and battery, shown as short live activities in the notch.
///
/// Volume comes from Core Audio property listeners. Brightness is read from the built-in display through
/// DisplayServices, when that framework is available. Battery state comes from IOKit power sources.
@MainActor
final class SystemMonitor: ObservableObject {
    enum HUDKind: String { case volume, brightness, ringer }

    struct HUD: Equatable {
        let kind: HUDKind
        let level: Double
        let muted: Bool
        let id: UUID
    }

    struct Battery: Equatable {
        let level: Int
        let isCharging: Bool
        let isPluggedIn: Bool
    }

    @Published private(set) var hud: HUD?
    @Published private(set) var battery: Battery?
    @Published private(set) var volume: Double = 0
    @Published private(set) var isMuted = false

    var onPluggedIn: ((Battery) -> Void)?
    var onLowBattery: ((Battery) -> Void)?

    private let settings: SettingsStore
    private var outputDevice: AudioDeviceID?
    private var listenersInstalled: AudioDeviceID?
    private var brightnessTimer: Timer?
    private var batteryTimer: Timer?
    private var hudTask: Task<Void, Never>?
    private var lastBrightness: Float?
    private var startedAt = Date()
    private var warnedLevels: Set<Int> = []

    private typealias BrightnessGetter = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private var brightnessGetter: BrightnessGetter?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func start() {
        startedAt = Date()
        installDefaultDeviceListener()
        attachToOutputDevice()

        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
           let symbol = dlsym(handle, "DisplayServicesGetBrightness") {
            brightnessGetter = unsafeBitCast(symbol, to: BrightnessGetter.self)
            brightnessTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollBrightness() }
            }
        }

        refreshBattery(notify: false)
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBattery(notify: true) }
        }
    }

    func stop() {
        brightnessTimer?.invalidate()
        batteryTimer?.invalidate()
    }

    // MARK: HUD

    private func showHUD(_ kind: HUDKind, level: Double, muted: Bool = false) {
        // Ignore the first readings after launch so the notch doesn't flash on start.
        guard Date().timeIntervalSince(startedAt) > 1.5 else { return }
        switch kind {
        case .volume: guard settings.volumeHUDEnabled else { return }
        case .brightness: guard settings.brightnessHUDEnabled else { return }
        case .ringer: guard settings.volumeHUDEnabled else { return }
        }
        hud = HUD(kind: kind, level: min(1, max(0, level)), muted: muted, id: UUID())
        hudTask?.cancel()
        hudTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.hud = nil
        }
    }

    // MARK: Volume

    private func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func installDefaultDeviceListener() {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attachToOutputDevice() }
        }
    }

    private func attachToOutputDevice() {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0
        else { return }
        outputDevice = deviceID
        if let reading = readVolume(deviceID) {
            volume = reading.level
            isMuted = reading.muted
        }
        guard listenersInstalled != deviceID else { return }
        listenersInstalled = deviceID

        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var watched = address(selector, scope: kAudioDevicePropertyScopeOutput)
            guard AudioObjectHasProperty(deviceID, &watched) else { continue }
            AudioObjectAddPropertyListenerBlock(deviceID, &watched, DispatchQueue.main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.volumeChanged(deviceID) }
            }
        }
    }

    private func readVolume(_ device: AudioDeviceID) -> (level: Double, muted: Bool)? {
        var level = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(device, &volumeAddress),
              AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &level) == noErr
        else { return nil }

        var muted = UInt32(0)
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddress = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        if AudioObjectHasProperty(device, &muteAddress) {
            AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &muteSize, &muted)
        }
        return (Double(level), muted != 0)
    }

    private func volumeChanged(_ device: AudioDeviceID) {
        guard device == outputDevice, let reading = readVolume(device) else { return }
        let muteChanged = reading.muted != isMuted
        let changed = abs(reading.level - volume) > 0.001 || muteChanged
        volume = reading.level
        isMuted = reading.muted
        // Muting or unmuting reads like the iPhone's switch: a bell and "Silent" or "Ring".
        if muteChanged { showHUD(.ringer, level: reading.level, muted: reading.muted) }
        else if changed { showHUD(.volume, level: reading.level, muted: reading.muted) }
    }

    // MARK: Brightness

    private func pollBrightness() {
        guard let brightnessGetter else { return }
        var value: Float = 0
        guard brightnessGetter(CGMainDisplayID(), &value) == 0 else { return }
        defer { lastBrightness = value }
        // macOS dims the screen on battery and brightens it on power by itself. Those changes
        // aren't the person's, so for a few seconds after the power source switches there's no
        // brightness HUD; the charging alert shows instead.
        let source = IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String?
        if source != lastPowerSource {
            if lastPowerSource != nil { powerSourceChanged = Date() }
            lastPowerSource = source
        }
        guard let last = lastBrightness, abs(last - value) > 0.004 else { return }
        if let changed = powerSourceChanged, Date().timeIntervalSince(changed) < 6 { return }
        showHUD(.brightness, level: Double(value))
    }

    private var lastPowerSource: String?
    private var powerSourceChanged: Date?

    // MARK: Battery

    private func refreshBattery(notify: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = max(1, description[kIOPSMaxCapacityKey] as? Int ?? 100)
            let state = Battery(
                level: Int((Double(current) / Double(maximum) * 100).rounded()),
                isCharging: description[kIOPSIsChargingKey] as? Bool ?? false,
                isPluggedIn: (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            )
            let previous = battery
            battery = state
            guard notify, let previous else { return }
            if state.isPluggedIn && !previous.isPluggedIn && settings.batteryActivityEnabled {
                onPluggedIn?(state)
            }
            if state.isPluggedIn { warnedLevels.removeAll() }
            for threshold in [20, 10, 5] where !state.isPluggedIn && state.level <= threshold && previous.level > threshold {
                if warnedLevels.insert(threshold).inserted && settings.batteryActivityEnabled {
                    onLowBattery?(state)
                }
            }
            return
        }
    }
}

/// Short alerts in the closed notch, like the Dynamic Island's system alerts.
/// A compact notice sits beside the camera; a banner grows the notch to show a title, detail and picture.
///
/// Every alert goes through one signal policy, so no source can flood the notch:
/// - the same alert twice within a few seconds is shown once;
/// - alerts wait their turn instead of covering each other, and a backlog plays faster;
/// - interruptions (other apps' notifications, device and track banners) are held while the person is busy
///   (a focus session, a call, a full-screen app) and summed up in one banner when that ends.
@MainActor
final class NoticeCenter: ObservableObject {
    /// compact sits beside the camera, banner grows the notch, app is another app's notification:
    /// its icon on the left, something about it on the right, and one line of content underneath.
    enum Style { case compact, banner, app }
    /// System alerts always show. Interruptions can be held during quiet time.
    enum Kind { case system, interruption }

    struct Notice: Identifiable, Equatable {
        let id = UUID()
        let symbol: String
        let title: String
        let detail: String?
        let tint: NoticeTint
        let style: Style
        let image: NSImage?
        let fileURL: URL?
        let progress: Double?
        /// The app the notice came from, opened when the banner is clicked.
        var appURL: URL? = nil
        /// A battery level to draw as a battery on the right, for charging and low-battery banners.
        var battery: Int? = nil
        var kind: Kind = .system
        var seconds: Double = 4
        /// The name of the app it came from, for the quiet-time summary.
        var source: String? = nil
        var date = Date()
        /// The app a notification came from, for its icon and what shows on the right.
        var bundleID: String? = nil
        /// How many notifications that app sent in the last minute, this one included.
        var count: Int = 1
        /// A song change: artwork on the left, the live music wave on the right.
        var isMedia = false

        var key: String { "\(title)|\(detail ?? "")" }

        static func == (lhs: Notice, rhs: Notice) -> Bool { lhs.id == rhs.id }
    }

    enum NoticeTint: String { case accent, mint, blue, red, yellow, orange, white }

    @Published private(set) var current: Notice?
    @Published private(set) var recent: [Notice] = []
    /// Interruptions held during quiet time, oldest first.
    @Published private(set) var held: [Notice] = []
    /// Why interruptions are being held right now ("Focus", "On a call", "Full screen"), or nil.
    @Published private(set) var quietReason: String?

    /// Asked once a second and before each interruption: the reason to hold interruptions, or nil.
    var quietCheck: (() -> String?)?
    /// Whether to show one summary banner when quiet time ends.
    var summarizeHeld: (() -> Bool)?

    private var queue: [Notice] = []
    private var lastShown: [String: Date] = [:]
    private var task: Task<Void, Never>?
    private var clock: Timer?

    static let duplicateWindow: TimeInterval = 6
    static let maxQueue = 6

    init() {
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshQuiet() }
        }
    }

    func show(
        _ title: String,
        detail: String? = nil,
        symbol: String = "bell.fill",
        tint: NoticeTint = .accent,
        style: Style = .compact,
        image: NSImage? = nil,
        fileURL: URL? = nil,
        progress: Double? = nil,
        appURL: URL? = nil,
        battery: Int? = nil,
        kind: Kind = .system,
        source: String? = nil,
        bundleID: String? = nil,
        count: Int = 1,
        isMedia: Bool = false,
        seconds: Double = 4
    ) {
        let notice = Notice(symbol: symbol, title: title, detail: detail, tint: tint, style: style, image: image, fileURL: fileURL, progress: progress, appURL: appURL, battery: battery, kind: kind, seconds: seconds, source: source, bundleID: bundleID, count: count, isMedia: isMedia)
        submit(notice)
    }

    private func submit(_ notice: Notice) {
        let now = Date()
        // Signal policy, rule 1: the same alert twice in a few seconds is one alert.
        if let last = lastShown[notice.key], now.timeIntervalSince(last) < Self.duplicateWindow { return }
        if current?.key == notice.key || queue.contains(where: { $0.key == notice.key }) { return }
        lastShown[notice.key] = now
        if lastShown.count > 200 { lastShown = lastShown.filter { now.timeIntervalSince($0.value) < 60 } }

        // Rule 2: interruptions wait while the person is busy.
        if notice.kind == .interruption, let reason = quietCheck?() {
            quietReason = reason
            held.append(notice)
            if held.count > 50 { held.removeFirst(held.count - 50) }
            remember(notice)
            return
        }

        remember(notice)
        // Rule 3: a compact alert replaces another compact one (volume, copy, unlock); everything else queues.
        if let shown = current, !(shown.style == .compact && notice.style == .compact) {
            queue.append(notice)
            if queue.count > Self.maxQueue { queue.removeFirst(queue.count - Self.maxQueue) }
            return
        }
        present(notice)
    }

    private func remember(_ notice: Notice) {
        recent.insert(notice, at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
    }

    private func present(_ notice: Notice) {
        current = notice
        // A backlog plays faster, but every banner stays long enough to read.
        let seconds = queue.isEmpty ? notice.seconds : max(1.8, notice.seconds * 0.6)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        current = nil
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        // Let the notch close for a beat between banners, like the Dynamic Island.
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            self?.present(next)
        }
    }

    func dismiss() {
        task?.cancel()
        current = nil
        advance()
    }

    /// Shows everything that was held, as one summary, and empties the hold.
    func releaseHeld() {
        let items = held
        held.removeAll()
        guard !items.isEmpty else { return }
        if items.count == 1, let only = items.first {
            var copy = only
            copy.kind = .system
            lastShown[copy.key] = nil
            submit(Notice(symbol: copy.symbol, title: copy.title, detail: copy.detail, tint: copy.tint, style: copy.style == .app ? .app : .banner, image: copy.image, fileURL: copy.fileURL, progress: copy.progress, appURL: copy.appURL, battery: copy.battery, kind: .system, seconds: copy.seconds, source: copy.source, bundleID: copy.bundleID, count: copy.count, isMedia: copy.isMedia))
            return
        }
        guard summarizeHeld?() ?? true else { return }
        var apps: [String] = []
        for item in items { if let name = item.source, !apps.contains(name) { apps.append(name) } }
        let named = apps.prefix(3).joined(separator: ", ") + (apps.count > 3 ? " and \(apps.count - 3) more" : "")
        let image = items.last?.image
        submit(Notice(symbol: "bell.badge.fill", title: "\(items.count) notifications while you were busy", detail: named.isEmpty ? nil : named, tint: .white, style: .banner, image: image, fileURL: nil, progress: nil, kind: .system, seconds: 6))
    }

    private func refreshQuiet() {
        let reason = quietCheck?()
        if reason != quietReason { quietReason = reason }
        if reason == nil, !held.isEmpty { releaseHeld() }
    }
}
