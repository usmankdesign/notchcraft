import Combine
import AppKit

enum MediaSource: String {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var appName: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }
}

struct NowPlaying: Equatable {
    var source: MediaSource
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var isPlaying: Bool
}

/// Now-playing info for Music and Spotify.
///
/// Track changes arrive as distributed notifications, which need no permission.
/// Controls, the play position and artwork go through AppleScript, so macOS asks once per app
/// for Automation access the first time you use them.
@MainActor
final class MediaController: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var needsAutomationPermission = false

    private var positionAnchor: Double = 0
    private var anchorDate = Date()
    private var artworkKey = ""
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var isPlaying: Bool { nowPlaying?.isPlaying ?? false }

    func position(at date: Date = Date()) -> Double {
        guard let nowPlaying else { return 0 }
        let elapsed = nowPlaying.isPlaying ? date.timeIntervalSince(anchorDate) : 0
        let position = max(0, positionAnchor + elapsed)
        return nowPlaying.duration > 0 ? min(position, nowPlaying.duration) : position
    }

    func start() {
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, "com.apple.Music.playerInfo") { [weak self] info in self?.handleMusic(info) }
        observe(distributed, "com.spotify.client.PlaybackStateChanged") { [weak self] info in self?.handleSpotify(info) }

        let workspace = NSWorkspace.shared.notificationCenter
        let token = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let bundleID, bundleID == self.nowPlaying?.source.rawValue else { return }
                self.clear()
            }
        }
        observers.append((workspace, token))

        refreshFromRunningApps()
    }

    func stop() {
        observers.forEach { center, token in center.removeObserver(token) }
        observers.removeAll()
    }

    private func observe(_ center: NotificationCenter, _ name: String, handler: @escaping ([AnyHashable: Any]) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { handler(info) }
        }
        observers.append((center, token))
    }

    // MARK: Updates

    private func handleMusic(_ info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped" else {
            if nowPlaying?.source == .music { clear() }
            return
        }
        let track = NowPlaying(
            source: .music,
            title: info["Name"] as? String ?? "Unknown track",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: ((info["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000,
            isPlaying: state == "Playing"
        )
        let position = AppleScript.run(#"tell application "Music" to get player position"#)?.doubleValue
        apply(track, position: position)
    }

    private func handleSpotify(_ info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped" else {
            if nowPlaying?.source == .spotify { clear() }
            return
        }
        let track = NowPlaying(
            source: .spotify,
            title: info["Name"] as? String ?? "Unknown track",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000,
            isPlaying: state == "Playing"
        )
        apply(track, position: (info["Playback Position"] as? NSNumber)?.doubleValue)
    }

    /// Reads the current state once at launch, for a player that was already running.
    private func refreshFromRunningApps() {
        for source in [MediaSource.spotify, .music] where AppleScript.isRunning(source.rawValue) {
            let durationDivisor = source == .spotify ? 1000.0 : 1.0
            let script = """
            tell application "\(source.appName)"
                if player state is stopped then return {"stopped"}
                set t to current track
                return {player state as text, name of t, artist of t, album of t, duration of t, player position}
            end tell
            """
            guard let result = AppleScript.run(script), result.numberOfItems >= 6,
                  let state = result.atIndex(1)?.stringValue, state != "stopped"
            else { continue }
            let track = NowPlaying(
                source: source,
                title: result.atIndex(2)?.stringValue ?? "Unknown track",
                artist: result.atIndex(3)?.stringValue ?? "",
                album: result.atIndex(4)?.stringValue ?? "",
                duration: (result.atIndex(5)?.doubleValue ?? 0) / durationDivisor,
                isPlaying: state == "playing"
            )
            apply(track, position: result.atIndex(6)?.doubleValue)
            if track.isPlaying { return }
        }
    }

    private func apply(_ track: NowPlaying, position: Double?) {
        let sameTrack = nowPlaying.map {
            $0.source == track.source && $0.title == track.title && $0.artist == track.artist
        } ?? false
        positionAnchor = position ?? (sameTrack ? self.position() : 0)
        anchorDate = Date()
        nowPlaying = track

        let key = "\(track.source.rawValue)|\(track.title)|\(track.album)"
        if key != artworkKey {
            artworkKey = key
            artwork = nil
            loadArtwork(for: track.source, key: key)
        }
    }

    private func clear() {
        nowPlaying = nil
        artwork = nil
        artworkKey = ""
    }

    private func loadArtwork(for source: MediaSource, key: String) {
        switch source {
        case .music:
            let script = #"tell application "Music" to get raw data of artwork 1 of current track"#
            if let data = AppleScript.run(script)?.data, let image = NSImage(data: data) {
                artwork = image
            }
        case .spotify:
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
        }
    }

    // MARK: Controls

    func playPause() {
        guard var track = nowPlaying else { return }
        if send("playpause") {
            positionAnchor = position()
            anchorDate = Date()
            track.isPlaying.toggle()
            nowPlaying = track
        }
    }

    func next() { send("next track") }

    func previous() { send("previous track") }

    func seek(to seconds: Double) {
        guard nowPlaying != nil else { return }
        if send("set player position to \(Int(seconds.rounded()))") {
            positionAnchor = seconds
            anchorDate = Date()
        }
    }

    func openPlayer(_ source: MediaSource) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    func isInstalled(_ source: MediaSource) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) != nil
    }

    @discardableResult
    private func send(_ command: String) -> Bool {
        guard let source = nowPlaying?.source else { return false }
        let ok = AppleScript.run("tell application \"\(source.appName)\" to \(command)") != nil
        needsAutomationPermission = !ok
        return ok
    }
}
