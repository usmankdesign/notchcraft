import AppKit

/// How much of their coding-agent limits the person has used, read from the agents' own local logs:
/// - Codex writes its rate limits (percent used and when each window resets) into `~/.codex/sessions`.
/// - Claude Code writes every message's token counts into `~/.claude/projects`. Anthropic doesn't log
///   the limit itself, so Notchcraft shows the tokens used in the current five-hour window and when it ends.
/// Nothing is sent anywhere; the files are only read.
@MainActor
final class AIUsage: ObservableObject {
    struct Limit: Equatable {
        let label: String
        let usedPercent: Double
        let resetsAt: Date?
    }

    struct ClaudeWindow: Equatable {
        let tokens: Int
        let messages: Int
        let endsAt: Date
    }

    @Published private(set) var codex: [Limit] = []
    @Published private(set) var claude: ClaudeWindow?
    @Published private(set) var lastRead: Date?

    private var timer: Timer?

    var hasAnything: Bool { !codex.isEmpty || claude != nil }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        Task.detached(priority: .utility) {
            let codex = Self.readCodex()
            let claude = Self.readClaude()
            await MainActor.run {
                self.codex = codex
                self.claude = claude
                self.lastRead = Date()
            }
        }
    }

    // MARK: Codex

    nonisolated static func readCodex() -> [Limit] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        guard let newest = recentFiles(in: root, extension: "jsonl", within: 7 * 86400).first,
              let text = tail(of: newest, bytes: 400_000)
        else { return [] }
        let modified = (try? newest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        for line in text.split(separator: "\n").reversed() {
            guard line.contains("rate_limits"),
                  let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            else { continue }
            let payload = object["payload"] as? [String: Any] ?? object
            guard let limits = payload["rate_limits"] as? [String: Any] else { continue }
            var result: [Limit] = []
            for (key, fallback) in [("primary", "5-hour"), ("secondary", "Weekly")] {
                guard let window = limits[key] as? [String: Any], let used = number(window["used_percent"]) else { continue }
                var label = fallback
                if let minutes = number(window["window_minutes"]) {
                    label = minutes >= 1440 * 6 ? "Weekly" : minutes >= 60 ? "\(Int(minutes / 60))-hour" : "\(Int(minutes))-minute"
                }
                var resets: Date?
                if let at = number(window["resets_at"]) { resets = Date(timeIntervalSince1970: at) }
                else if let seconds = number(window["resets_in_seconds"]) { resets = modified.addingTimeInterval(seconds) }
                // A window that has already reset is back to zero.
                let percent = (resets.map { $0 < Date() } ?? false) ? 0 : used
                result.append(Limit(label: label, usedPercent: percent, resetsAt: resets))
            }
            return result
        }
        return []
    }

    // MARK: Claude Code

    nonisolated static func readClaude() -> ClaudeWindow? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let files = recentFiles(in: root, extension: "jsonl", within: 6 * 3600)
        guard !files.isEmpty else { return nil }
        let since = Date().addingTimeInterval(-5 * 3600)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var entries: [(Date, Int)] = []
        var seen = Set<String>()
        for file in files.prefix(40) {
            guard let text = tail(of: file, bytes: 4_000_000) else { continue }
            for line in text.split(separator: "\n") where line.contains("\"usage\"") {
                guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let stamp = object["timestamp"] as? String, let date = iso.date(from: stamp), date > since,
                      let message = object["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any]
                else { continue }
                // The same message can be logged more than once; count it once.
                let id = (message["id"] as? String ?? "") + (object["requestId"] as? String ?? "")
                if !id.isEmpty { guard seen.insert(id).inserted else { continue } }
                let tokens = ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                    .compactMap { number(usage[$0]) }.reduce(0, +)
                entries.append((date, Int(tokens)))
            }
        }
        guard !entries.isEmpty else { return nil }
        entries.sort { $0.0 < $1.0 }
        // Windows start on the hour of the first message and last five hours, like Claude's own limits.
        var start = floorHour(entries[0].0)
        var tokens = 0, messages = 0
        for (date, count) in entries {
            if date >= start.addingTimeInterval(5 * 3600) {
                start = floorHour(date)
                tokens = 0
                messages = 0
            }
            tokens += count
            messages += 1
        }
        let end = start.addingTimeInterval(5 * 3600)
        guard end > Date() else { return nil }
        return ClaudeWindow(tokens: tokens, messages: messages, endsAt: end)
    }

    // MARK: Files

    nonisolated private static func floorHour(_ date: Date) -> Date {
        Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
    }

    nonisolated private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }

    nonisolated private static func recentFiles(in root: URL, extension ext: String, within seconds: TimeInterval) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let cutoff = Date().addingTimeInterval(-seconds)
        var found: [(URL, Date)] = []
        for case let url as URL in walker where url.pathExtension == ext {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified > cutoff else { continue }
            found.append((url, modified))
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// The last bytes of a file, starting at a full line.
    nonisolated private static func tail(of url: URL, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), var text = String(data: data, encoding: .utf8) else { return nil }
        if start > 0, let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
        return text
    }
}
