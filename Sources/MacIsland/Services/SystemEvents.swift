import AppKit
import Carbon
import Combine
import CoreAudio
import CoreMediaIO
import Network

/// Mac system moments the notch reacts to, the way the Dynamic Island reacts to iPhone events:
/// headphones connecting, Caps Lock, keyboard layout, camera and microphone in use,
/// going offline, Low Power Mode, new screenshots and finished downloads.
@MainActor
final class SystemEvents: ObservableObject {
    /// Privacy indicators, like the green and orange dots on iPhone.
    @Published private(set) var cameraInUse = false
    @Published private(set) var microphoneInUse = false

    var onNotice: ((String, String?, String, NoticeCenter.NoticeTint, NoticeCenter.Style, NSImage?, URL?) -> Void)?
    /// Bluetooth headphones becoming the output: the connection island, not a banner.
    var onDevice: ((String, String) -> Void)?
    var onNewFile: ((URL) -> Void)?

    private let settings: SettingsStore
    private var timer: Timer?
    private var capsLockOn = false
    private var lastOutputDevice: AudioDeviceID = 0
    private var startedAt = Date()
    private var pathMonitor: NWPathMonitor?
    private var wasOnline: Bool?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenshotQuery: NSMetadataQuery?
    private var downloadQuery: NSMetadataQuery?
    private var seenFiles: Set<String> = []

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func start() {
        startedAt = Date()
        capsLockOn = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        lastOutputDevice = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) ?? 0

        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }

        var outputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outputAddress, DispatchQueue.main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.outputDeviceChanged() }
        }

        let distributed = DistributedNotificationCenter.default()
        let inputToken = distributed.addObserver(
            forName: Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.inputSourceChanged() }
        }
        observers.append((distributed, inputToken))

        let powerToken = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lowPowerChanged() }
        }
        observers.append((NotificationCenter.default, powerToken))

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.networkChanged(online: online) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.macnotch.network"))
        pathMonitor = monitor

        startFileQueries()
    }

    func stop() {
        timer?.invalidate()
        pathMonitor?.cancel()
        screenshotQuery?.stop()
        downloadQuery?.stop()
        observers.forEach { center, token in center.removeObserver(token) }
        observers.removeAll()
    }

    private var settled: Bool { Date().timeIntervalSince(startedAt) > 2 }

    private func notice(_ title: String, _ detail: String?, _ symbol: String, _ tint: NoticeCenter.NoticeTint, _ style: NoticeCenter.Style = .compact, image: NSImage? = nil, file: URL? = nil) {
        guard settled else { return }
        onNotice?(title, detail, symbol, tint, style, image, file)
    }

    // MARK: Polling: Caps Lock, camera, microphone

    private func poll() {
        let caps = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        if caps != capsLockOn {
            capsLockOn = caps
            if settings.capsLockActivity {
                notice(caps ? "Caps Lock on" : "Caps Lock off", nil, caps ? "capslock.fill" : "capslock", caps ? .accent : .white)
            }
        }

        if settings.privacyIndicators {
            let mic = Self.isRunningSomewhere(Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice))
            if mic != microphoneInUse { microphoneInUse = mic }
            let camera = Self.anyCameraRunning()
            if camera != cameraInUse { cameraInUse = camera }
        } else if cameraInUse || microphoneInUse {
            cameraInUse = false
            microphoneInUse = false
        }
    }

    // MARK: Audio output (AirPods, speakers, displays)

    private func outputDeviceChanged() {
        guard let device = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice), device != lastOutputDevice else { return }
        lastOutputDevice = device
        guard settings.audioDeviceActivity else { return }
        let name = Self.deviceName(device) ?? "Audio output"
        let lower = name.lowercased()
        let symbol: String
        if lower.contains("airpods max") { symbol = "airpodsmax" }
        else if lower.contains("airpods pro") { symbol = "airpodspro" }
        else if lower.contains("airpods") { symbol = "airpods" }
        else if lower.contains("beats") || lower.contains("headphone") || lower.contains("buds") { symbol = "headphones" }
        else if Self.transportType(device) == kAudioDeviceTransportTypeBluetooth { symbol = "headphones" }
        else if lower.contains("display") || lower.contains("tv") || lower.contains("hdmi") { symbol = "tv" }
        else if Self.transportType(device) == kAudioDeviceTransportTypeAirPlay { symbol = "airplayaudio" }
        else { symbol = "speaker.wave.2.fill" }
        if Self.transportType(device) == kAudioDeviceTransportTypeBluetooth || ["airpods", "airpodspro", "airpodsmax", "headphones"].contains(symbol) {
            onDevice?(name, symbol)
            return
        }
        notice(name, "Connected", symbol, .white, .banner)
    }

    // MARK: Keyboard layout

    private func inputSourceChanged() {
        guard settings.inputSourceActivity,
              let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyLocalizedName)
        else { return }
        let name = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
        notice(name, nil, "keyboard", .white)
    }

    // MARK: Power and network

    private func lowPowerChanged() {
        guard settings.batteryActivityEnabled else { return }
        let on = ProcessInfo.processInfo.isLowPowerModeEnabled
        notice(on ? "Low Power Mode on" : "Low Power Mode off", nil, on ? "battery.25percent" : "battery.100percent", on ? .yellow : .white)
    }

    private func networkChanged(online: Bool) {
        defer { wasOnline = online }
        guard let wasOnline, wasOnline != online, settings.networkActivity else { return }
        if online {
            notice("Back online", nil, "wifi", .mint)
        } else {
            notice("You're offline", nil, "wifi.slash", .red)
        }
    }

    // MARK: Screenshots and downloads

    private func startFileQueries() {
        let since = Date() as NSDate

        let screenshots = NSMetadataQuery()
        screenshots.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemContentCreationDate >= %@", since)
        screenshots.searchScopes = [NSMetadataQueryUserHomeScope]
        start(screenshots) { [weak self] url in self?.screenshotTaken(url) }
        screenshotQuery = screenshots

        let downloads = NSMetadataQuery()
        downloads.predicate = NSPredicate(format: "kMDItemDownloadedDate >= %@", since)
        downloads.searchScopes = [NSMetadataQueryUserHomeScope]
        start(downloads) { [weak self] url in self?.downloadFinished(url) }
        downloadQuery = downloads
    }

    private func start(_ query: NSMetadataQuery, handler: @escaping (URL) -> Void) {
        let token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { [weak self] note in
            let added = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem]) ?? []
            let paths = added.compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
            MainActor.assumeIsolated {
                guard let self else { return }
                for path in paths where self.seenFiles.insert(path).inserted {
                    handler(URL(fileURLWithPath: path))
                }
            }
        }
        observers.append((NotificationCenter.default, token))
        query.start()
    }

    private func screenshotTaken(_ url: URL) {
        guard settings.screenshotActivity else { return }
        let image = NSImage(contentsOf: url)
        let isVideo = ["mov", "mp4"].contains(url.pathExtension.lowercased())
        notice(isVideo ? "Screen recording saved" : "Screenshot saved", "Drag it from the shelf, or click to preview", isVideo ? "record.circle" : "camera.viewfinder", .white, .banner, image: image, file: url)
        if settings.screenshotsToShelf { onNewFile?(url) }
    }

    private func downloadFinished(_ url: URL) {
        guard settings.downloadActivity else { return }
        let ext = url.pathExtension.lowercased()
        guard !["download", "crdownload", "part", "tmp"].contains(ext) else { return }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        notice("Downloaded", url.lastPathComponent, "arrow.down.circle.fill", .blue, .banner, image: icon, file: url)
        if settings.downloadsToShelf { onNewFile?(url) }
    }

    // MARK: Core Audio and Core Media helpers

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return nil }
        return device
    }

    private static func deviceName(_ device: AudioDeviceID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    private static func transportType(_ device: AudioDeviceID) -> UInt32 {
        var type = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &type)
        return type
    }

    private static func isRunningSomewhere(_ device: AudioDeviceID?) -> Bool {
        guard let device else { return false }
        var running = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    private static func anyCameraRunning() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize = UInt32(0)
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &dataSize) == noErr, dataSize > 0 else { return false }
        let count = Int(dataSize) / MemoryLayout<CMIOObjectID>.size
        var devices = [CMIOObjectID](repeating: 0, count: count)
        var used = UInt32(0)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, dataSize, &used, &devices) == noErr else { return false }
        for device in devices {
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            var running = UInt32(0)
            var runningUsed = UInt32(0)
            if CMIOObjectGetPropertyData(device, &runningAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runningUsed, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }
}
