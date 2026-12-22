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
    enum HUDKind: String { case volume, brightness }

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
        let changed = abs(reading.level - volume) > 0.001 || reading.muted != isMuted
        volume = reading.level
        isMuted = reading.muted
        if changed { showHUD(.volume, level: reading.level, muted: reading.muted) }
    }

    // MARK: Brightness

    private func pollBrightness() {
        guard let brightnessGetter else { return }
        var value: Float = 0
        guard brightnessGetter(CGMainDisplayID(), &value) == 0 else { return }
        defer { lastBrightness = value }
        guard let last = lastBrightness, abs(last - value) > 0.004 else { return }
        showHUD(.brightness, level: Double(value))
    }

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
@MainActor
final class NoticeCenter: ObservableObject {
    enum Style { case compact, banner }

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

        static func == (lhs: Notice, rhs: Notice) -> Bool { lhs.id == rhs.id }
    }

    enum NoticeTint: String { case accent, mint, blue, red, yellow, orange, white }

    @Published private(set) var current: Notice?
    @Published private(set) var recent: [Notice] = []
    private var task: Task<Void, Never>?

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
        seconds: Double = 4
    ) {
        let notice = Notice(symbol: symbol, title: title, detail: detail, tint: tint, style: style, image: image, fileURL: fileURL, progress: progress, appURL: appURL, battery: battery)
        current = notice
        recent.insert(notice, at: 0)
        if recent.count > 20 { recent.removeLast(recent.count - 20) }
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.current = nil
        }
    }

    func dismiss() {
        task?.cancel()
        current = nil
    }
}
