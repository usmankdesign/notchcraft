import AppKit
import CoreAudio
import CoreLocation
import IOBluetooth
import IOKit.pwr_mgt

/// Live CPU, memory, disk and network numbers, plus connected Bluetooth devices, for the System panel.
@MainActor
final class SystemStats: ObservableObject {
    struct Device: Identifiable, Equatable {
        let id: String
        let name: String
        let symbol: String
        let battery: Int?
    }

    @Published private(set) var cpu: Double = 0
    @Published private(set) var cpuHistory: [Double] = Array(repeating: 0, count: 30)
    @Published private(set) var memoryUsed: Double = 0
    @Published private(set) var memoryHistory: [Double] = Array(repeating: 0, count: 30)
    @Published private(set) var memoryTotal: Double = Double(ProcessInfo.processInfo.physicalMemory)
    @Published private(set) var diskFree: Double = 0
    @Published private(set) var diskTotal: Double = 0
    @Published private(set) var downloadRate: Double = 0
    @Published private(set) var uploadRate: Double = 0
    @Published private(set) var devices: [Device] = []
    @Published private(set) var uptime: TimeInterval = 0

    private var timer: Timer?
    private var users = 0
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    private var slowTick = 0

    /// Sampling only runs while a panel is showing the numbers.
    func begin() {
        users += 1
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func end() {
        users = max(0, users - 1)
        if users == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    private func sample() {
        if let ticks = Self.cpuTicks() {
            if let last = lastTicks, ticks.total > last.total {
                cpu = Double(ticks.busy - last.busy) / Double(ticks.total - last.total)
                cpuHistory.append(cpu)
                if cpuHistory.count > 30 { cpuHistory.removeFirst(cpuHistory.count - 30) }
            }
            lastTicks = ticks
        }
        memoryUsed = Self.memoryInUse()
        if memoryTotal > 0 {
            memoryHistory.append(memoryUsed / memoryTotal)
            if memoryHistory.count > 30 { memoryHistory.removeFirst(memoryHistory.count - 30) }
        }
        if let net = Self.networkBytes() {
            let now = Date()
            if let last = lastNet, now > last.at, net.rx >= last.rx, net.tx >= last.tx {
                let seconds = now.timeIntervalSince(last.at)
                downloadRate = Double(net.rx - last.rx) / seconds
                uploadRate = Double(net.tx - last.tx) / seconds
            }
            lastNet = (net.rx, net.tx, now)
        }
        uptime = ProcessInfo.processInfo.systemUptime
        if slowTick % 5 == 0 {
            if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
                diskFree = Double(values.volumeAvailableCapacityForImportantUsage ?? 0)
                diskTotal = Double(values.volumeTotalCapacity ?? 0)
            }
            devices = Self.connectedDevices()
        }
        slowTick += 1
    }

    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + idle + nice)
    }

    static func memoryInUse() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = Double(vm_kernel_page_size)
        // The same sum Activity Monitor calls "Memory Used": app memory, wired and compressed.
        let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        return (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
    }

    static func networkBytes() -> (rx: UInt64, tx: UInt64)? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let name = String(cString: entry.pointee.ifa_name)
            if let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
               name.hasPrefix("en") || name.hasPrefix("pdp_ip"),
               let data = entry.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                rx += UInt64(data.pointee.ifi_ibytes)
                tx += UInt64(data.pointee.ifi_obytes)
            }
            cursor = entry.pointee.ifa_next
        }
        return (rx, tx)
    }

    static func connectedDevices() -> [Device] {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        return paired.filter { $0.isConnected() }.map { device in
            let name = device.name ?? "Device"
            let symbol: String
            switch BluetoothWatcher.kind(of: device) {
            case .audio: symbol = name.lowercased().contains("airpods") ? "airpods" : "headphones"
            case .keyboard: symbol = "keyboard.fill"
            case .mouse: symbol = "magicmouse.fill"
            case .trackpad: symbol = "rectangle.and.hand.point.up.left.fill"
            case .gamepad: symbol = "gamecontroller.fill"
            case .phone: symbol = "iphone"
            case .other: symbol = "dot.radiowaves.left.and.right"
            }
            return Device(id: device.addressString ?? name, name: name, symbol: symbol, battery: BluetoothWatcher.battery(named: name))
        }
    }
}

/// Current weather from Open-Meteo (free, no account) for the Mac's location.
@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Current: Equatable {
        var temperature: Double
        var high: Double
        var low: Double
        var code: Int
        var place: String
        var hours: [Hour] = []
    }

    struct Hour: Equatable, Identifiable {
        var id: String { label }
        let label: String
        let temperature: Double
        let code: Int
    }

    @Published private(set) var current: Current?
    @Published private(set) var needsPermission = false

    private let manager = CLLocationManager()
    private var lastFetch = Date.distantPast
    private var location: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func refreshIfNeeded() {
        guard Date().timeIntervalSince(lastFetch) > 1800 || current == nil, !fetching else { return }
        if current != nil { scheduleRetry() }
        fetching = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            break
        default:
            manager.requestLocation()
        }
        // If Location Services doesn't answer quickly, or is off, use the approximate city
        // of the network connection instead, so the widget never sits on "Getting weather…".
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, self.current == nil || Date().timeIntervalSince(self.lastFetch) > 1800 else {
                self?.fetching = false
                self?.scheduleRetry()
                return
            }
            await self.fetchApproximate()
            self.fetching = false
            self.scheduleRetry()
        }
    }

    private var fetching = false

    /// The approximate place of the network connection, from the first of three free lookups that answers.
    /// Each can be rate-limited or blocked on some networks, which is what left the widget on "Getting weather…".
    private func fetchApproximate() async {
        let sources: [(String, String, String, String)] = [
            ("https://ipapi.co/json/", "latitude", "longitude", "city"),
            ("https://ipwho.is/", "latitude", "longitude", "city"),
            ("https://get.geojs.io/v1/ip/geo.json", "latitude", "longitude", "city"),
        ]
        for (address, latKey, lonKey, cityKey) in sources {
            guard let url = URL(string: address),
                  let reply = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 6)),
                  let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
                  let lat = Self.coordinate(json[latKey]), let lon = Self.coordinate(json[lonKey])
            else { continue }
            await fetch(CLLocation(latitude: lat, longitude: lon), knownPlace: json[cityKey] as? String)
            if current != nil { return }
        }
    }

    /// Some lookups send coordinates as numbers, others as strings.
    private static func coordinate(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private var retryTask: Task<Void, Never>?

    /// Keeps trying every 30 seconds until the first reading arrives, then every half hour.
    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.current == nil ? 30 : 1800))
            guard let self, !Task.isCancelled else { return }
            self.lastFetch = .distantPast
            self.refreshIfNeeded()
        }
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.needsPermission = false
            if status == .authorizedAlways { self.manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in await self.fetch(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func fetch(_ location: CLLocation, knownPlace: String? = nil) async {
        lastFetch = Date()
        let lat = location.coordinate.latitude, lon = location.coordinate.longitude
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code&hourly=temperature_2m,weather_code&forecast_hours=6&daily=temperature_2m_max,temperature_2m_min&forecast_days=1&timezone=auto") else { return }
        guard let reply = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
              let now = json["current"] as? [String: Any],
              let daily = json["daily"] as? [String: Any]
        else { return }
        var place = knownPlace ?? ""
        if place.isEmpty { place = (try? await CLGeocoder().reverseGeocodeLocation(location).first?.locality) ?? "" }
        var hours: [Hour] = []
        if let hourly = json["hourly"] as? [String: Any],
           let times = hourly["time"] as? [String],
           let temps = hourly["temperature_2m"] as? [Double],
           let codes = hourly["weather_code"] as? [Int] {
            let parser = DateFormatter()
            parser.dateFormat = "yyyy-MM-dd'T'HH:mm"
            for index in 0..<min(times.count, temps.count, codes.count, 6) {
                let date = parser.date(from: times[index]) ?? Date()
                let label = index == 0 ? "Now" : date.formatted(.dateTime.hour())
                hours.append(Hour(label: label, temperature: temps[index], code: codes[index]))
            }
        }
        current = Current(
            temperature: now["temperature_2m"] as? Double ?? 0,
            high: (daily["temperature_2m_max"] as? [Double])?.first ?? 0,
            low: (daily["temperature_2m_min"] as? [Double])?.first ?? 0,
            code: now["weather_code"] as? Int ?? 0,
            place: place,
            hours: hours
        )
    }

    /// WMO weather codes as SF Symbols.
    static func symbol(for code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1, 2: "cloud.sun.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.sun.fill"
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Cloudy"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61...67, 80...82: "Rain"
        case 71...77, 85, 86: "Snow"
        case 95...99: "Thunderstorm"
        default: "—"
        }
    }
}

/// One-tap Mac switches, like Control Center inside the notch.
@MainActor
final class QuickToggles: ObservableObject {
    @Published private(set) var keepAwake = false
    @Published private(set) var micMuted = false
    @Published private(set) var desktopIconsHidden = false
    @Published private(set) var hiddenFilesShown = false
    @Published private(set) var darkMode = false
    @Published private(set) var nightShift = false
    @Published private(set) var trueTone = false
    /// Night Shift and True Tone come from a private macOS framework; these say whether it answered.
    @Published private(set) var nightShiftAvailable = false
    @Published private(set) var trueToneAvailable = false

    var onNotice: ((String, String?, String) -> Void)?
    private var assertion: IOPMAssertionID = 0
    private var cleanWindows: [NSWindow] = []

    func refresh() {
        darkMode = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        micMuted = Self.inputMuted() ?? false
        desktopIconsHidden = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool == false
        hiddenFilesShown = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "AppleShowAllFiles") ?? false
        if let shift = DisplayTint.nightShiftActive() { nightShift = shift; nightShiftAvailable = true } else { nightShiftAvailable = false }
        if let tone = DisplayTint.trueToneEnabled() { trueTone = tone; trueToneAvailable = true } else { trueToneAvailable = false }
    }

    func toggleNightShift() {
        let target = !nightShift
        if DisplayTint.setNightShift(target) {
            nightShift = target
            onNotice?(target ? "Night Shift on" : "Night Shift off", nil, target ? "moon.circle.fill" : "moon.circle")
        } else {
            onNotice?("Night Shift isn't available", nil, "moon.circle")
        }
    }

    func toggleTrueTone() {
        let target = !trueTone
        if DisplayTint.setTrueTone(target) {
            trueTone = target
            onNotice?(target ? "True Tone on" : "True Tone off", nil, "sun.max.circle.fill")
        } else {
            onNotice?("True Tone isn't available on this display", nil, "sun.max.circle")
        }
    }

    func toggleKeepAwake() {
        if keepAwake {
            IOPMAssertionRelease(assertion)
            keepAwake = false
            onNotice?("Sleep allowed", nil, "moon.zzz.fill")
        } else {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Notchcraft keep awake" as CFString, &assertion)
            keepAwake = result == kIOReturnSuccess
            if keepAwake { onNotice?("Staying awake", "Until you turn it off", "cup.and.saucer.fill") }
        }
    }

    func toggleDarkMode() {
        run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"]) { [weak self] in
            self?.refresh()
        }
    }

    func toggleMic() {
        let target = !(Self.inputMuted() ?? false)
        if Self.setInputMuted(target) {
            micMuted = target
            onNotice?(target ? "Microphone off" : "Microphone on", nil, target ? "mic.slash.fill" : "mic.fill")
        } else {
            onNotice?("Can't mute this microphone", nil, "mic.fill")
        }
    }

    func toggleDesktopIcons() {
        let hide = !desktopIconsHidden
        run("/bin/sh", ["-c", "defaults write com.apple.finder CreateDesktop -bool \(hide ? "false" : "true") && killall Finder"]) { [weak self] in
            self?.desktopIconsHidden = hide
        }
    }

    func toggleHiddenFiles() {
        let show = !hiddenFilesShown
        run("/bin/sh", ["-c", "defaults write com.apple.finder AppleShowAllFiles -bool \(show ? "true" : "false") && killall Finder"]) { [weak self] in
            self?.hiddenFilesShown = show
        }
    }

    func lockScreen() {
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    func screenshot() {
        run("/usr/sbin/screencapture", ["-iU"])
    }

    func pickColor() {
        NSColorSampler().show { [weak self] color in
            guard let color = color?.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int(round(color.redComponent * 255)), Int(round(color.greenComponent * 255)), Int(round(color.blueComponent * 255)))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hex, forType: .string)
            MainActor.assumeIsolated { self?.onNotice?(hex, "Copied", "eyedropper.halffull") }
        }
    }

    /// Fills every screen with black so you can wipe it. Press any key or click to finish.
    func screenClean() {
        guard cleanWindows.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let window = CleanWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let label = NSTextField(labelWithString: "Screen Clean · press any key or click to finish")
            label.textColor = NSColor.white.withAlphaComponent(0.35)
            label.font = .systemFont(ofSize: 15, weight: .medium)
            label.sizeToFit()
            label.frame.origin = CGPoint(x: (screen.frame.width - label.frame.width) / 2, y: 60)
            window.contentView?.addSubview(label)
            window.onFinish = { [weak self] in self?.finishClean() }
            window.setFrame(screen.frame, display: true)
            window.makeKeyAndOrderFront(nil)
            cleanWindows.append(window)
        }
    }

    private func finishClean() {
        cleanWindows.forEach { $0.orderOut(nil) }
        cleanWindows.removeAll()
    }

    private func run(_ path: String, _ arguments: [String], then: (() -> Void)? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { then?() } }
        }
        try? process.run()
    }

    private static func inputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        return device
    }

    static func inputMuted() -> Bool? {
        guard let device = inputDevice() else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    static func setInputMuted(_ muted: Bool) -> Bool {
        guard let device = inputDevice() else { return false }
        var value: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

final class CleanWindow: NSWindow {
    var onFinish: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { onFinish?() }
    override func mouseDown(with event: NSEvent) { onFinish?() }
}


/// Night Shift and True Tone, through CoreBrightness, the private framework Control Center uses.
/// Every call checks that the class and method exist first, so a macOS update that changes them only
/// hides the toggles instead of crashing.
@MainActor
enum DisplayTint {
    private static let loaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil
    }()

    private static let blueLight: NSObject? = {
        guard loaded, let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        return type.init()
    }()

    private static let trueToneClient: NSObject? = {
        guard loaded, let type = NSClassFromString("CBTrueToneClient") as? NSObject.Type else { return nil }
        return type.init()
    }()

    private typealias GetStatus = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
    private typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Bool
    private typealias GetBool = @convention(c) (AnyObject, Selector) -> Bool

    static func nightShiftActive() -> Bool? {
        let selector = NSSelectorFromString("getBlueLightStatus:")
        guard let client = blueLight, client.responds(to: selector) else { return nil }
        let call = unsafeBitCast(client.method(for: selector), to: GetStatus.self)
        // The status struct starts with two BOOLs: active, then enabled.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
        guard call(client, selector, buffer) else { return nil }
        return buffer.load(as: UInt8.self) != 0
    }

    static func setNightShift(_ on: Bool) -> Bool {
        let selector = NSSelectorFromString("setEnabled:")
        guard let client = blueLight, client.responds(to: selector) else { return false }
        let call = unsafeBitCast(client.method(for: selector), to: SetBool.self)
        return call(client, selector, on)
    }

    static func trueToneEnabled() -> Bool? {
        let supported = NSSelectorFromString("supported"), enabled = NSSelectorFromString("enabled")
        guard let client = trueToneClient, client.responds(to: supported), client.responds(to: enabled) else { return nil }
        guard unsafeBitCast(client.method(for: supported), to: GetBool.self)(client, supported) else { return nil }
        return unsafeBitCast(client.method(for: enabled), to: GetBool.self)(client, enabled)
    }

    static func setTrueTone(_ on: Bool) -> Bool {
        let selector = NSSelectorFromString("setEnabled:")
        guard trueToneEnabled() != nil, let client = trueToneClient, client.responds(to: selector) else { return false }
        return unsafeBitCast(client.method(for: selector), to: SetBool.self)(client, selector, on)
    }
}
