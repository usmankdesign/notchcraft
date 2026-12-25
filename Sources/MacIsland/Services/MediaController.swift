import CoreImage
import SwiftUI
import AppKit
import Combine

struct NowPlaying: Equatable {
    var bundleID: String
    var appName: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var isPlaying: Bool
}

enum MediaSourcePreference: String, CaseIterable, Identifiable, Codable {
    case automatic, music, spotify
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Any app (recommended)"
        case .music: "Music only"
        case .spotify: "Spotify only"
        }
    }
}

/// Now Playing for every app on the Mac.
///
/// The main source is a small bridge to the MediaRemote framework that runs inside /usr/bin/perl,
/// which macOS lets read Now Playing. That covers Music, Spotify, Safari, Chrome, Podcasts, VLC,
/// IINA, YouTube in a browser and anything else that reports what it plays.
/// If the bridge can't run, Music and Spotify still work through their own notifications and AppleScript.
@MainActor
final class MediaController: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying? {
        didSet { nowPlayingChanged(from: oldValue) }
    }
    /// True once real media has been playing for a moment. Short system sounds, notification
    /// chimes and blips with no title never turn on the activity.
    @Published private(set) var isSettledPlaying = false
    /// Called when the song changes while music is playing, for the "peek" in the closed notch.
    var onTrackChange: ((NowPlaying, NSImage?) -> Void)?
    private var settleTask: Task<Void, Never>?
    @Published private(set) var artwork: NSImage? {
        didSet { artworkTint = Self.vividColor(from: artwork) }
    }
    /// A bright colour taken from the album art, for the visualizer and the glow behind the player.
    @Published private(set) var artworkTint: Color = Theme.accent
    @Published private(set) var needsAutomationPermission = false
    @Published private(set) var bridgeActive = false

    private let settings: SettingsStore
    private var positionAnchor: Double = 0
    private var anchorDate = Date()
    private var artworkKey = ""
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var bridge: Process?
    private var bridgeRestarts = 0
    private let lineBuffer = LockedBox(Data())

    init(settings: SettingsStore) {
        self.settings = settings
    }

    var isPlaying: Bool { nowPlaying?.isPlaying ?? false }

    func position(at date: Date = Date()) -> Double {
        guard let nowPlaying else { return 0 }
        let elapsed = nowPlaying.isPlaying ? date.timeIntervalSince(anchorDate) : 0
        let position = max(0, positionAnchor + elapsed)
        return nowPlaying.duration > 0 ? min(position, nowPlaying.duration) : position
    }

    func appIcon() -> NSImage? {
        guard let id = nowPlaying?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    // MARK: Start

    func start() {
        startLegacyObservers()
        startBridge()
        refreshFromRunningApps()
    }

    func stop() {
        observers.forEach { center, token in center.removeObserver(token) }
        observers.removeAll()
        bridge?.terminationHandler = nil
        bridge?.terminate()
        bridge = nil
    }

    private static var bridgeLibrary: URL? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("libMediaRemoteBridge.dylib"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("libMediaRemoteBridge.dylib")
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static let perlLoader = """
    use DynaLoader;
    my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
    my $sym = DynaLoader::dl_find_symbol($lib, $ARGV[1]) or die DynaLoader::dl_error();
    DynaLoader::dl_install_xsub("main::bridge", $sym);
    bridge();
    """

    private func startBridge() {
        guard let library = Self.bridgeLibrary else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.perlLoader, library.path, "notchbridge_stream"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()

        let buffer = lineBuffer
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            var lines: [Data] = []
            buffer.mutate { data in
                data.append(chunk)
                while let newline = data.firstIndex(of: 0x0A) {
                    lines.append(data[data.startIndex..<newline])
                    data.removeSubrange(data.startIndex...newline)
                }
            }
            let objects = lines.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            guard !objects.isEmpty else { return }
            let box = UncheckedBox(objects)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    box.value.forEach { self?.handleBridge($0) }
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.bridgeEnded() }
            }
        }
        do {
            try process.run()
            bridge = process
        } catch {
            NSLog("MacIsland media bridge did not start: \(error)")
        }
    }

    private func bridgeEnded() {
        bridgeActive = false
        bridge = nil
        guard bridgeRestarts < 5 else { return }
        bridgeRestarts += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.startBridge()
        }
    }

    private func handleBridge(_ object: [String: Any]) {
        if object["ready"] != nil {
            bridgeActive = true
            bridgeRestarts = 0
            return
        }
        if object["error"] != nil { return }
        if object["empty"] != nil {
            guard bridgeActive else { return }
            // macOS drops the Now Playing info a little after a pause. While the app is still open,
            // keep its song as paused, the way NotchNook and Control Center do; quitting it clears it.
            if var track = nowPlaying,
               NSRunningApplication.runningApplications(withBundleIdentifier: track.bundleID).isEmpty == false {
                if track.isPlaying {
                    positionAnchor = position()
                    anchorDate = Date()
                    track.isPlaying = false
                    nowPlaying = track
                }
            } else {
                clear()
            }
            return
        }
        guard let title = object["title"] as? String else { return }
        let parent = object["parent"] as? String
        let bundle = (parent?.isEmpty == false ? parent : nil) ?? (object["bundle"] as? String) ?? ""
        guard allows(bundle) else { return }

        let track = NowPlaying(
            bundleID: bundle,
            appName: Self.appName(for: bundle),
            title: title,
            artist: object["artist"] as? String ?? "",
            album: object["album"] as? String ?? "",
            duration: (object["duration"] as? NSNumber)?.doubleValue ?? 0,
            isPlaying: (object["playing"] as? NSNumber)?.boolValue ?? false
        )
        let key = "\(bundle)|\(title)|\(track.album)"
        if let encoded = object["artwork"] as? String, let data = Data(base64Encoded: encoded), let image = NSImage(data: data) {
            artworkKey = key
            artwork = image
        } else if key != artworkKey {
            artworkKey = key
            artwork = nil
            loadArtworkWithScript(for: bundle, key: key)
        }
        positionAnchor = (object["elapsed"] as? NSNumber)?.doubleValue ?? position()
        anchorDate = Date()
        nowPlaying = track
    }

    private func allows(_ bundle: String) -> Bool {
        switch settings.mediaSource {
        case .automatic: true
        case .music: bundle == "com.apple.Music"
        case .spotify: bundle == "com.spotify.client"
        }
    }

    static func appName(for bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return "Media" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Music and Spotify fallback

    private func startLegacyObservers() {
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, "com.apple.Music.playerInfo") { [weak self] info in self?.handleLegacy(info, bundle: "com.apple.Music", durationKey: "Total Time", positionKey: nil) }
        observe(distributed, "com.spotify.client.PlaybackStateChanged") { [weak self] info in self?.handleLegacy(info, bundle: "com.spotify.client", durationKey: "Duration", positionKey: "Playback Position") }

        let workspace = NSWorkspace.shared.notificationCenter
        let token = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let bundleID, bundleID == self.nowPlaying?.bundleID else { return }
                self.clear()
            }
        }
        observers.append((workspace, token))
    }

    private func observe(_ center: NotificationCenter, _ name: String, handler: @escaping ([AnyHashable: Any]) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { handler(info) }
        }
        observers.append((center, token))
    }

    private func handleLegacy(_ info: [AnyHashable: Any], bundle: String, durationKey: String, positionKey: String?) {
        guard !bridgeActive, allows(bundle) else { return }
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped" else {
            if nowPlaying?.bundleID == bundle { clear() }
            return
        }
        let track = NowPlaying(
            bundleID: bundle,
            appName: Self.appName(for: bundle),
            title: info["Name"] as? String ?? "Unknown track",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: ((info[durationKey] as? NSNumber)?.doubleValue ?? 0) / 1000,
            isPlaying: state == "Playing"
        )
        var position: Double?
        if let positionKey { position = (info[positionKey] as? NSNumber)?.doubleValue }
        if position == nil, bundle == "com.apple.Music" {
            position = AppleScript.run(#"tell application "Music" to get player position"#)?.doubleValue
        }
        applyLegacy(track, position: position)
    }

    private func refreshFromRunningApps() {
        for bundle in ["com.spotify.client", "com.apple.Music"] where AppleScript.isRunning(bundle) && allows(bundle) {
            let name = bundle == "com.apple.Music" ? "Music" : "Spotify"
            let divisor = bundle == "com.spotify.client" ? 1000.0 : 1.0
            let script = """
            tell application "\(name)"
                if player state is stopped then return {"stopped"}
                set t to current track
                return {player state as text, name of t, artist of t, album of t, duration of t, player position}
            end tell
            """
            guard let result = AppleScript.run(script), result.numberOfItems >= 6,
                  let state = result.atIndex(1)?.stringValue, state != "stopped"
            else { continue }
            let track = NowPlaying(
                bundleID: bundle,
                appName: name,
                title: result.atIndex(2)?.stringValue ?? "Unknown track",
                artist: result.atIndex(3)?.stringValue ?? "",
                album: result.atIndex(4)?.stringValue ?? "",
                duration: (result.atIndex(5)?.doubleValue ?? 0) / divisor,
                isPlaying: state == "playing"
            )
            applyLegacy(track, position: result.atIndex(6)?.doubleValue)
            if track.isPlaying { return }
        }
    }

    private func applyLegacy(_ track: NowPlaying, position: Double?) {
        let sameTrack = nowPlaying.map { $0.bundleID == track.bundleID && $0.title == track.title } ?? false
        positionAnchor = position ?? (sameTrack ? self.position() : 0)
        anchorDate = Date()
        nowPlaying = track
        let key = "\(track.bundleID)|\(track.title)|\(track.album)"
        if key != artworkKey {
            artworkKey = key
            artwork = nil
            loadArtworkWithScript(for: track.bundleID, key: key)
        }
    }

    private func loadArtworkWithScript(for bundle: String, key: String) {
        switch bundle {
        case "com.apple.Music":
            if let data = AppleScript.run(#"tell application "Music" to get raw data of artwork 1 of current track"#)?.data,
               let image = NSImage(data: data) {
                artwork = image
            }
        case "com.spotify.client":
            guard let string = AppleScript.run(#"tell application "Spotify" to get artwork url of current track"#)?.stringValue,
                  let url = URL(string: string)
            else { return }
            Task { [weak self] in
                guard let result = try? await URLSession.shared.data(from: url),
                      let image = NSImage(data: result.0)
                else { return }
                guard let self, self.artworkKey == key else { return }
                self.artwork = image
            }
        default:
            break
        }
    }

    private func clear() {
        nowPlaying = nil
        artwork = nil
        artworkKey = ""
    }

    // MARK: Controls

    func playPause() {
        guard var track = nowPlaying else { return }
        if send("toggle", script: "playpause") {
            positionAnchor = position()
            anchorDate = Date()
            track.isPlaying.toggle()
            nowPlaying = track
        }
    }

    func next() { send("next", script: "next track") }

    /// Shuffle and repeat, as Spotify and Music show them. Other players get the system command.
    @Published private(set) var shuffleOn = false
    @Published private(set) var repeatOn = false

    func toggleShuffle() {
        if runModeScript(music: "set shuffle enabled to not shuffle enabled", spotify: "set shuffling to not shuffling") || send("shuffle", script: "") {
            shuffleOn.toggle()
        }
    }

    func toggleRepeat() {
        let music = "if song repeat is off then\nset song repeat to all\nelse\nset song repeat to off\nend if"
        if runModeScript(music: music, spotify: "set repeating to not repeating") || send("repeat", script: "") {
            repeatOn.toggle()
        }
    }

    /// Spotify and Music take shuffle and repeat by AppleScript, which is more reliable than the system command.
    private func runModeScript(music: String, spotify: String) -> Bool {
        guard let bundle = nowPlaying?.bundleID, ["com.apple.Music", "com.spotify.client"].contains(bundle) else { return false }
        let name = bundle == "com.apple.Music" ? "Music" : "Spotify"
        let ok = AppleScript.run("tell application \"\(name)\"\n\(bundle == "com.apple.Music" ? music : spotify)\nend tell") != nil
        needsAutomationPermission = !ok
        return ok
    }

    /// Reads shuffle and repeat from Spotify or Music, so the buttons start out right.
    func refreshModes() {
        guard let bundle = nowPlaying?.bundleID, ["com.apple.Music", "com.spotify.client"].contains(bundle) else { return }
        let name = bundle == "com.apple.Music" ? "Music" : "Spotify"
        let shuffle = bundle == "com.apple.Music" ? "shuffle enabled" : "shuffling"
        let repeatQuery = bundle == "com.apple.Music" ? "(song repeat is not off)" : "repeating"
        guard let result = AppleScript.run("tell application \"\(name)\" to return {\(shuffle), \(repeatQuery)}"),
              result.numberOfItems == 2 else { return }
        shuffleOn = result.atIndex(1)?.booleanValue ?? false
        repeatOn = result.atIndex(2)?.booleanValue ?? false
    }

    func previous() { send("previous", script: "previous track") }

    func seek(to seconds: Double) {
        guard nowPlaying != nil else { return }
        if send("seek", script: "set player position to \(Int(seconds.rounded()))", seek: seconds) {
            positionAnchor = seconds
            anchorDate = Date()
        }
    }

    func openSourceApp() {
        guard let id = nowPlaying?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    func openPlayer(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    @discardableResult
    private func send(_ command: String, script: String, seek: Double? = nil) -> Bool {
        if bridgeActive, let library = Self.bridgeLibrary {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", Self.perlLoader, library.path, "notchbridge_command"]
            var environment = ProcessInfo.processInfo.environment
            environment["NOTCHBRIDGE_COMMAND"] = command
            if let seek { environment["NOTCHBRIDGE_SEEK"] = String(seek) }
            process.environment = environment
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do {
                try process.run()
                return true
            } catch {
                NSLog("MacIsland media command failed: \(error)")
            }
        }
        guard let bundle = nowPlaying?.bundleID, ["com.apple.Music", "com.spotify.client"].contains(bundle) else { return false }
        let name = bundle == "com.apple.Music" ? "Music" : "Spotify"
        let ok = AppleScript.run("tell application \"\(name)\" to \(script)") != nil
        needsAutomationPermission = !ok
        return ok
    }

    /// Averages the artwork, then lifts saturation and brightness so the colour reads on black.
    static func vividColor(from image: NSImage?) -> Color {
        guard let image, let tiff = image.tiffRepresentation, let input = CIImage(data: tiff) else { return Theme.accent }
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return Theme.accent }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let average = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.usingColorSpace(.deviceRGB)?.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        // Grey artwork gets the system accent instead of a muddy grey.
        guard saturation > 0.12 else { return Theme.accent }
        return Color(nsColor: NSColor(hue: hue, saturation: min(1, max(0.55, saturation * 1.4)), brightness: max(0.85, brightness), alpha: 1))
    }

    /// Apps that report "now playing" for sounds that aren't media.
    static let ignoredMediaSources: Set<String> = [
        "com.apple.notificationcenterui", "com.apple.UserNotificationCenter", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.SiriNCService", "com.apple.FaceTime", "com.apple.Photos",
    ]

    /// The app whose music really played this session. Pausing it keeps the activity in the notch,
    /// like NotchNook; a paused track that never played here (say, from before login) doesn't show.
    @Published private(set) var sessionApp: String?

    var isPausedSession: Bool {
        guard let track = nowPlaying, !track.isPlaying, isRealMedia else { return false }
        return track.bundleID == sessionApp
    }

    /// The app whose music already played this session, playing or paused. Resuming it shows at once,
    /// with no settle delay, so pausing and playing from the notch never makes the activity blink.
    var isSessionMedia: Bool {
        guard let track = nowPlaying, isRealMedia else { return false }
        return track.bundleID == sessionApp
    }

    var isRealMedia: Bool {
        guard let track = nowPlaying else { return false }
        if Self.ignoredMediaSources.contains(track.bundleID) { return false }
        if track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        // A known length under 15 seconds is a sound effect, not a song or video.
        if track.duration > 0 && track.duration < 15 { return false }
        return true
    }

    private func nowPlayingChanged(from old: NowPlaying?) {
        let playing = nowPlaying?.isPlaying == true && isRealMedia
        if !playing {
            settleTask?.cancel()
            settleTask = nil
            if isSettledPlaying { isSettledPlaying = false }
        } else if !isSettledPlaying && settleTask == nil {
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self, !Task.isCancelled else { return }
                self.settleTask = nil
                if self.nowPlaying?.isPlaying == true && self.isRealMedia {
                    self.isSettledPlaying = true
                    self.sessionApp = self.nowPlaying?.bundleID
                }
            }
        }
        if let track = nowPlaying, let old, track.isPlaying, isSettledPlaying,
           old.title != track.title || old.bundleID != track.bundleID {
            let current = track
            Task { @MainActor [weak self] in
                // Give the new artwork a moment to arrive.
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, self.nowPlaying?.title == current.title else { return }
                self.onTrackChange?(current, self.artwork)
            }
        }
    }
}
