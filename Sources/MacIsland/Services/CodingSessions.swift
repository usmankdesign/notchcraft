import AppKit
import Combine
import Foundation
import SwiftUI

/// Recent coding-agent sessions on this Mac, read from the files the agents keep themselves:
/// Claude Code in `~/.claude/projects`, Codex in `~/.codex/sessions`. Nothing is sent anywhere.
@MainActor
final class CodingSessions: ObservableObject {
    enum Agent: String, CaseIterable, Identifiable {
        case claude, codex
        var id: String { rawValue }
        var title: String { self == .claude ? "Claude Code" : "Codex" }
        var symbol: String { self == .claude ? "sparkle" : "terminal.fill" }
        var tint: Color { self == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color(white: 0.9) }
    }

    struct Session: Identifiable, Equatable {
        /// The agent's own session id, used to resume it.
        let sessionID: String
        let agent: Agent
        let file: URL
        var title: String
        var cwd: String?
        var model: String?
        var messages: Int
        var tokens: Int
        var started: Date
        var updated: Date

        /// The file, since a resumed conversation can share its session id with an earlier one.
        var id: String { file.path }

        var project: String { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Unknown folder" }
        /// Written to in the last two minutes, so the agent is most likely still working.
        var isActive: Bool { Date().timeIntervalSince(updated) < 120 }
    }

    struct Message: Identifiable, Equatable {
        enum Role { case user, assistant, tool }
        let id: Int
        let role: Role
        let text: String
        let date: Date?
    }

    @Published private(set) var sessions: [Session] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastRefresh: Date?

    private var cache: [URL: (Date, Session)] = [:]

    var activeCount: Int { sessions.filter(\.isActive).count }

    func count(for agent: Agent?) -> Int {
        agent.map { a in sessions.filter { $0.agent == a }.count } ?? sessions.count
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        let cached = cache
        Task.detached(priority: .utility) {
            let result = Self.scan(cache: cached)
            await MainActor.run {
                self.cache = result.cache
                self.sessions = result.sessions
                self.isLoading = false
                self.lastRefresh = Date()
            }
        }
    }

    /// Refreshes if the list is older than half a minute, for when the panel opens.
    func refreshIfStale() {
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 30 { return }
        refresh()
    }

    // MARK: Resume

    /// Opens Terminal in the session's folder and picks the conversation up where it left off.
    func resume(_ session: Session) {
        let folder = session.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        let command = session.agent == .claude ? "claude --resume \(session.sessionID)" : "codex resume \(session.sessionID)"
        let script = """
        #!/bin/zsh -l
        cd \(Self.shellQuote(folder)) || exit 1
        clear
        \(command)
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("macisland-resume-\(session.sessionID.prefix(8)).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch { return }
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        if let terminal {
            NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func revealFolder(_ session: Session) {
        guard let cwd = session.cwd else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
    }

    nonisolated static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Transcript

    nonisolated static func transcript(for session: Session) async -> [Message] {
        await Task.detached(priority: .userInitiated) { () -> [Message] in
            guard let text = readTail(session.file, bytes: 6_000_000) else { return [] }
            var messages: [Message] = []
            var index = 0
            func add(_ role: Message.Role, _ text: String, _ date: Date?) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                messages.append(Message(id: index, role: role, text: trimmed, date: date))
                index += 1
            }
            for line in text.split(separator: "\n") {
                guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                let date = (object["timestamp"] as? String).flatMap(parseDate)
                switch session.agent {
                case .claude:
                    guard let type = object["type"] as? String, type == "user" || type == "assistant",
                          let message = object["message"] as? [String: Any] else { continue }
                    for part in claudeParts(message["content"]) {
                        switch part {
                        case .text(let value):
                            if type == "user", isNoise(value) { continue }
                            add(type == "user" ? .user : .assistant, value, date)
                        case .tool(let name, let summary):
                            add(.tool, summary.isEmpty ? name : "\(name) · \(summary)", date)
                        case .result:
                            continue
                        }
                    }
                case .codex:
                    guard object["type"] as? String == "response_item", let payload = object["payload"] as? [String: Any] else { continue }
                    switch (payload["type"] as? String) ?? "" {
                    case "message":
                        let role = payload["role"] as? String
                        let value = codexText(payload["content"])
                        if role == "user", isNoise(value) { continue }
                        add(role == "user" ? .user : .assistant, value, date)
                    case "function_call", "local_shell_call", "custom_tool_call":
                        let name = payload["name"] as? String ?? "shell"
                        let arguments = (payload["arguments"] as? String) ?? (payload["input"] as? String) ?? ""
                        add(.tool, "\(name) · \(String(arguments.prefix(160)))", date)
                    default:
                        continue
                    }
                }
            }
            return Array(messages.suffix(400))
        }.value
    }

    // MARK: Scanning

    private struct ScanResult: Sendable {
        let sessions: [Session]
        let cache: [URL: (Date, Session)]
    }

    nonisolated private static func scan(cache: [URL: (Date, Session)]) -> ScanResult {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var files: [(URL, Date, Agent)] = []
        files += recentFiles(in: home.appendingPathComponent(".claude/projects"), within: 30 * 86400).map { ($0.0, $0.1, .claude) }
        files += recentFiles(in: home.appendingPathComponent(".codex/sessions"), within: 30 * 86400).map { ($0.0, $0.1, .codex) }
        files.sort { $0.1 > $1.1 }
        var newCache: [URL: (Date, Session)] = [:]
        var sessions: [Session] = []
        for (url, modified, agent) in files.prefix(60) {
            if let hit = cache[url], hit.0 == modified {
                newCache[url] = hit
                sessions.append(hit.1)
                continue
            }
            let parsed = agent == .claude ? parseClaude(url, modified: modified) : parseCodex(url, modified: modified)
            guard let session = parsed else { continue }
            newCache[url] = (modified, session)
            sessions.append(session)
        }
        return ScanResult(sessions: sessions, cache: newCache)
    }

    nonisolated private static func parseClaude(_ url: URL, modified: Date) -> Session? {
        guard let read = readSummaryLines(url) else { return nil }
        let (lines, approximate) = read
        var id = url.deletingPathExtension().lastPathComponent
        var title: String?
        var summary: String?
        var cwd: String?
        var model: String?
        var started: Date?
        var userMessages = 0
        var assistantIDs = Set<String>()
        var tokens = 0
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let type = object["type"] as? String
            if type == "summary", let text = object["summary"] as? String { summary = text; continue }
            if let value = object["sessionId"] as? String { id = value }
            if cwd == nil, let value = object["cwd"] as? String { cwd = value }
            if started == nil, let stamp = object["timestamp"] as? String { started = parseDate(stamp) }
            guard let message = object["message"] as? [String: Any] else { continue }
            if type == "user" {
                let texts = claudeParts(message["content"]).compactMap { part -> String? in
                    if case .text(let value) = part, !isNoise(value) { return value }
                    return nil
                }
                if let first = texts.first {
                    userMessages += 1
                    if title == nil { title = first }
                }
            } else if type == "assistant" {
                if let value = message["model"] as? String, !value.hasPrefix("<") { model = value }
                let messageID = message["id"] as? String ?? UUID().uuidString
                if assistantIDs.insert(messageID).inserted, let usage = message["usage"] as? [String: Any] {
                    tokens += ["input_tokens", "output_tokens", "cache_creation_input_tokens"]
                        .compactMap { (usage[$0] as? NSNumber)?.intValue }.reduce(0, +)
                }
            }
        }
        guard let heading = summary ?? title else { return nil }
        let count = approximate ? max(userMessages + assistantIDs.count, lines.count / 3) : userMessages + assistantIDs.count
        return Session(sessionID: id, agent: .claude, file: url, title: clean(heading), cwd: cwd, model: model.map(shortModel),
                       messages: count, tokens: tokens, started: started ?? modified, updated: modified)
    }

    nonisolated private static func parseCodex(_ url: URL, modified: Date) -> Session? {
        guard let read = readSummaryLines(url) else { return nil }
        let lines = read.0
        var id = url.deletingPathExtension().lastPathComponent
        var title: String?
        var cwd: String?
        var model: String?
        var started: Date?
        var messages = 0
        var tokens = 0
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { continue }
            if started == nil, let stamp = object["timestamp"] as? String { started = parseDate(stamp) }
            switch (object["type"] as? String) ?? "" {
            case "session_meta":
                if let value = payload["id"] as? String { id = value }
                if let value = payload["cwd"] as? String { cwd = value }
            case "turn_context":
                if let value = payload["model"] as? String { model = value }
                if cwd == nil, let value = payload["cwd"] as? String { cwd = value }
            case "response_item":
                guard payload["type"] as? String == "message" else { continue }
                let text = codexText(payload["content"])
                if payload["role"] as? String == "user" {
                    guard !isNoise(text) else { continue }
                    if title == nil { title = text }
                }
                messages += 1
            case "event_msg":
                if payload["type"] as? String == "token_count",
                   let info = payload["info"] as? [String: Any],
                   let total = info["total_token_usage"] as? [String: Any],
                   let value = (total["total_tokens"] as? NSNumber)?.intValue {
                    tokens = max(tokens, value)
                }
            default:
                continue
            }
        }
        guard let title else { return nil }
        return Session(sessionID: id, agent: .codex, file: url, title: clean(title), cwd: cwd, model: model,
                       messages: messages, tokens: tokens, started: started ?? modified, updated: modified)
    }

    // MARK: Helpers

    private enum Part { case text(String), tool(String, String), result }

    nonisolated private static func claudeParts(_ content: Any?) -> [Part] {
        if let text = content as? String { return [.text(text)] }
        guard let items = content as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            switch (item["type"] as? String) ?? "" {
            case "text": return (item["text"] as? String).map { Part.text($0) }
            case "tool_use":
                let name = item["name"] as? String ?? "tool"
                let input = item["input"] as? [String: Any] ?? [:]
                let summary = (input["command"] ?? input["file_path"] ?? input["pattern"] ?? input["url"] ?? input["description"]) as? String ?? ""
                return .tool(name, String(summary.prefix(160)))
            case "tool_result": return .result
            default: return nil
            }
        }
    }

    nonisolated private static func codexText(_ content: Any?) -> String {
        guard let items = content as? [[String: Any]] else { return content as? String ?? "" }
        return items.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// Lines the agents add for themselves: slash commands, system reminders, environment notes.
    nonisolated private static func isNoise(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("<") || trimmed.hasPrefix("Caveat:") || trimmed.hasPrefix("[Request interrupted")
            || trimmed.hasPrefix("[Image") || trimmed.hasPrefix("This session is being continued")
    }

    nonisolated private static func clean(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > 160 ? String(flat.prefix(159)) + "…" : flat
    }

    /// "claude-opus-4-5-20251101" → "Opus 4.5", "claude-sonnet-5-5" → "Sonnet 5.5".
    nonisolated private static func shortModel(_ model: String) -> String {
        let parts = model.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
        guard let family = parts.first else { return model }
        let numbers = parts.dropFirst().filter { $0.count <= 2 && Int($0) != nil }
        return family.prefix(1).uppercased() + family.dropFirst() + (numbers.isEmpty ? "" : " " + numbers.joined(separator: "."))
    }

    nonisolated static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// A small file is read whole; a big one by its start and end, which hold the title and the latest state.
    nonisolated private static func readSummaryLines(_ url: URL) -> ([Substring], Bool)? {
        let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0
        if size <= 3_000_000 {
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
            return (text.split(separator: "\n"), false)
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 400_000)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let tail = readTail(url, bytes: 800_000) ?? ""
        var lines = head.split(separator: "\n")
        if !lines.isEmpty { lines.removeLast() }
        return (lines + tail.split(separator: "\n"), true)
    }

    nonisolated static func readTail(_ url: URL, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), var text = String(data: data, encoding: .utf8) else { return nil }
        if start > 0, let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
        return text
    }

    nonisolated private static func recentFiles(in root: URL, within seconds: TimeInterval) -> [(URL, Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let cutoff = Date().addingTimeInterval(-seconds)
        var found: [(URL, Date)] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified > cutoff else { continue }
            found.append((url, modified))
        }
        return found
    }
}

