import AppKit
import SQLite3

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

    struct CursorUsage: Equatable {
        let usedPercent: Double
        let resetsAt: Date?
        let plan: String?
    }

    @Published private(set) var codex: [Limit] = []
    @Published private(set) var claude: ClaudeWindow?
    @Published private(set) var cursor: CursorUsage?
    /// Claude Code is installed on this Mac (it has a ~/.claude folder).
    @Published private(set) var claudeInstalled = false
    /// A `claude` process is running right now.
    @Published private(set) var claudeRunning = false
    @Published private(set) var codexRunning = false
    @Published private(set) var lastRead: Date?

    /// Set from Settings: whether Notchcraft may use Cursor's saved sign-in to ask cursor.com for usage.
    var cursorAllowed: () -> Bool = { true }

    private var timer: Timer?

    var hasAnything: Bool { !codex.isEmpty || claude != nil || claudeInstalled || cursor != nil }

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
        let allowCursor = cursorAllowed()
        Task.detached(priority: .utility) {
            let codex = Self.readCodex()
            let claude = Self.readClaude()
            let home = FileManager.default.homeDirectoryForCurrentUser
            let installed = FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path)
            let running = Self.runningProcesses()
            let cursor = allowCursor ? await Self.readCursor() : nil
            await MainActor.run {
                self.codex = codex
                self.claude = claude
                self.claudeInstalled = installed
                self.claudeRunning = running.contains("claude")
                self.codexRunning = running.contains("codex")
                self.cursor = cursor
                self.lastRead = Date()
            }
        }
    }

    // MARK: Processes

    /// The names of running processes, lowercased. Only names are read.
    nonisolated static func runningProcesses() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(max(0, filled))) where pid > 0 {
            if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
                names.insert(String(cString: buffer).lowercased())
            }
        }
        return names
    }

    // MARK: Cursor

    /// Cursor's monthly usage, the way NotchNook shows it: Cursor keeps its sign-in in a local database,
    /// and its own website reports usage for that account. The sign-in is read only to ask cursor.com,
    /// is never stored by Notchcraft and goes nowhere else.
    nonisolated static func readCursor() async -> CursorUsage? {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
        guard FileManager.default.fileExists(atPath: path), let token = sqliteValue(path, key: "cursorAuth/accessToken"),
              let user = jwtSubject(token) else { return nil }
        let userID = user.split(separator: "|").last.map(String.init) ?? user
        let cookie = "WorkosCursorSessionToken=\(userID)%3A%3A\(token)"

        func get(_ address: String) async -> [String: Any]? {
            guard let url = URL(string: address) else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            guard let reply = try? await URLSession.shared.data(for: request),
                  (reply.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any]
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ value: Any?) -> Date? {
            guard let text = value as? String else { return nil }
            return iso.date(from: text) ?? ISO8601DateFormatter().date(from: text)
        }

        // Newer plans: a usage summary with the billing cycle and the plan's included usage.
        if let summary = await get("https://cursor.com/api/usage-summary") {
            let individual = summary["individualUsage"] as? [String: Any]
            let plan = individual?["plan"] as? [String: Any]
            let resets = date(summary["billingCycleEnd"])
            if let plan, let used = number(plan["used"]), let limit = number(plan["limit"]), limit > 0 {
                return CursorUsage(usedPercent: min(100, used / limit * 100), resetsAt: resets, plan: summary["membershipType"] as? String)
            }
            if let plan, let percent = number(plan["totalPercentUsed"]) ?? number(plan["percentUsed"]) {
                return CursorUsage(usedPercent: min(100, percent), resetsAt: resets, plan: summary["membershipType"] as? String)
            }
            if resets != nil { return CursorUsage(usedPercent: 0, resetsAt: resets, plan: summary["membershipType"] as? String) }
        }
        // Older plans: requests used out of the month's allowance.
        if let usage = await get("https://cursor.com/api/usage?user=\(userID)") {
            let premium = usage["gpt-4"] as? [String: Any]
            let used = number(premium?["numRequests"]) ?? 0
            let start = date(usage["startOfMonth"])
            let resets = start.flatMap { Calendar.current.date(byAdding: .month, value: 1, to: $0) }
            if let limit = number(premium?["maxRequestUsage"]), limit > 0 {
                return CursorUsage(usedPercent: min(100, used / limit * 100), resetsAt: resets, plan: nil)
            }
            return CursorUsage(usedPercent: 0, resetsAt: resets, plan: nil)
        }
        return nil
    }

    nonisolated private static func sqliteValue(_ path: String, key: String) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ?1", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, key, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        if let text = sqlite3_column_text(statement, 0) { return String(cString: text) }
        if let blob = sqlite3_column_blob(statement, 0) {
            let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0)))
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    nonisolated private static func jwtSubject(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["sub"] as? String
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
