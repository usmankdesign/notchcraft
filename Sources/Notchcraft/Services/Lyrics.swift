import AppKit

/// Time-synced lyrics for the song that's playing, from LRCLIB (lrclib.net), a free and open lyrics
/// database with no account or key. Only the song's title, artist, album and length are sent, and only
/// while lyrics are turned on. Lyrics are kept in memory for the session.
@MainActor
final class LyricsService: ObservableObject {
    struct Line: Equatable { let time: Double; let text: String }

    enum State: Equatable { case off, loading, synced([Line]), plain(String), none }

    @Published private(set) var state: State = .off

    private let settings: SettingsStore
    private var key = ""
    private var cache: [String: State] = [:]
    private var task: Task<Void, Never>?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// The line playing at a position, and the next one.
    func lines(at position: Double) -> (current: String?, next: String?) {
        guard case .synced(let lines) = state, !lines.isEmpty else { return (nil, nil) }
        // Show a line a beat early, the way karaoke apps do.
        let index = lines.lastIndex { $0.time <= position + 0.25 }
        guard let index else { return (nil, lines.first?.text) }
        let next = index + 1 < lines.count ? lines[index + 1].text : nil
        return (lines[index].text, next)
    }

    func update(for track: NowPlaying?) {
        guard settings.lyricsEnabled, let track, !track.title.isEmpty else {
            task?.cancel()
            key = ""
            state = .off
            return
        }
        let newKey = "\(track.artist)|\(track.title)"
        guard newKey != key else { return }
        key = newKey
        if let cached = cache[newKey] { state = cached; return }
        state = .loading
        task?.cancel()
        task = Task { [weak self] in
            let result = await Self.fetch(track)
            guard !Task.isCancelled, let self, self.key == newKey else { return }
            self.cache[newKey] = result
            self.state = result
        }
    }

    private static func fetch(_ track: NowPlaying) async -> State {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist),
        ]
        if !track.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: track.album)) }
        if track.duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))) }
        components.queryItems = items
        if let state = await request(components.url!) { return state }
        // No exact match: search by title and artist instead.
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = Array(items.prefix(2))
        guard let url = search.url,
              let reply = try? await URLSession.shared.data(for: makeRequest(url)),
              let list = try? JSONSerialization.jsonObject(with: reply.0) as? [[String: Any]],
              let best = list.first(where: { ($0["syncedLyrics"] as? String)?.isEmpty == false }) ?? list.first
        else { return .none }
        return parse(best)
    }

    private static func request(_ url: URL) async -> State? {
        guard let reply = try? await URLSession.shared.data(for: makeRequest(url)),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any]
        else { return nil }
        let state = parse(object)
        return state == .none ? nil : state
    }

    private static func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Notchcraft (https://github.com/usmankdesign/notchcraft)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func parse(_ object: [String: Any]) -> State {
        if object["instrumental"] as? Bool == true { return .none }
        if let synced = object["syncedLyrics"] as? String, !synced.isEmpty {
            let lines = synced.split(separator: "\n").compactMap(parseLine)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = object["plainLyrics"] as? String, !plain.isEmpty { return .plain(plain) }
        return .none
    }

    /// "[01:23.45] words" → (83.45, "words")
    private static func parseLine(_ raw: Substring) -> Line? {
        guard raw.hasPrefix("["), let close = raw.firstIndex(of: "]") else { return nil }
        let stamp = raw[raw.index(after: raw.startIndex)..<close].split(separator: ":")
        guard stamp.count == 2, let minutes = Double(stamp[0]), let seconds = Double(stamp[1]) else { return nil }
        let text = raw[raw.index(after: close)...].trimmingCharacters(in: .whitespaces)
        return Line(time: minutes * 60 + seconds, text: text.isEmpty ? "♪" : text)
    }
}
