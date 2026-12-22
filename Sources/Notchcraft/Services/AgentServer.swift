import Combine
import Foundation
import Network
import Security

struct AgentRequest: Identifiable, Equatable {
    let id = UUID()
    let source: String
    let title: String
    let detail: String
    let cwd: String?
    let receivedAt = Date()

    static func == (lhs: AgentRequest, rhs: AgentRequest) -> Bool { lhs.id == rhs.id }
}

enum AgentDecision: String {
    case allow, deny, timeout
}

struct AgentHistoryEntry: Identifiable {
    let id = UUID()
    let request: AgentRequest
    let decision: AgentDecision
    let decidedAt = Date()
}

/// A small HTTP server on 127.0.0.1 that lets coding agents and scripts ask for approval in the notch.
///
/// Endpoints:
/// - `GET  /v1/health` — no token needed.
/// - `POST /v1/ask` — `{"title", "detail", "source", "cwd", "timeout"}` → `{"decision": "allow" | "deny" | "timeout"}`.
/// - `POST /v1/hooks/claude-code` — Claude Code hook input. PreToolUse waits for a decision; Stop and Notification show a notice.
/// - `POST /v1/hooks/codex` — the JSON Codex passes to its `notify` program; shows a notice.
/// - `POST /v1/notify` — `{"title", "detail", "symbol"}` shows a notice in the notch.
///
/// The connection stays open until you decide. Every request except health needs
/// `Authorization: Bearer <token>`, read from `~/Library/Application Support/Notchcraft/agent-token`.
@MainActor
final class AgentServer: ObservableObject {
    @Published private(set) var queue: [AgentRequest] = []
    @Published private(set) var history: [AgentHistoryEntry] = []
    @Published private(set) var isListening = false
    @Published private(set) var lastError: String?
    @Published private(set) var token: String

    var onNewRequest: ((AgentRequest) -> Void)?
    var onQueueEmptied: (() -> Void)?
    /// Shows a short notice in the notch: title, detail, SF Symbol name.
    var onNotice: ((String, String?, String) -> Void)?
    var onActivity: (([String: Any]) -> String?)?

    private let settings: SettingsStore
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: HTTPConnection] = [:]
    private var requestByConnection: [ObjectIdentifier: UUID] = [:]
    private var replies: [UUID: (AgentDecision) -> Void] = [:]

    init(settings: SettingsStore) {
        self.settings = settings
        token = AgentToken.loadOrCreate()
    }

    // MARK: Lifecycle

    func start(port: Int) {
        stop()
        guard (1024...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            lastError = "Port must be between 1024 and 65535."
            return
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            lastError = error.localizedDescription
            isListening = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isListening = false
        for id in Array(replies.keys) { decide(id, .timeout) }
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        requestByConnection.removeAll()
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            isListening = true
            lastError = nil
        case .failed(let error):
            isListening = false
            lastError = error.localizedDescription
        case .cancelled:
            isListening = false
        default:
            break
        }
    }

    // MARK: Decisions

    func allowCurrent() {
        if let first = queue.first { decide(first.id, .allow) }
    }

    func denyCurrent() {
        if let first = queue.first { decide(first.id, .deny) }
    }

    func decide(_ id: UUID, _ decision: AgentDecision) {
        guard let reply = replies.removeValue(forKey: id) else { return }
        if let index = queue.firstIndex(where: { $0.id == id }) {
            let request = queue.remove(at: index)
            history.insert(AgentHistoryEntry(request: request, decision: decision), at: 0)
            if history.count > 20 { history.removeLast(history.count - 20) }
        }
        reply(decision)
        if queue.isEmpty { onQueueEmptied?() }
    }

    func regenerateToken() {
        token = AgentToken.regenerate()
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let http = HTTPConnection(connection: connection)
        let key = ObjectIdentifier(http)
        connections[key] = http
        http.onRequest = { [weak self, weak http] request in
            guard let self, let http else { return }
            self.route(request, on: http)
        }
        http.onClose = { [weak self] in
            self?.connectionClosed(key)
        }
        http.start()
    }

    /// If the agent gives up (Ctrl-C, timeout) before you answer, drop its request.
    private func connectionClosed(_ key: ObjectIdentifier) {
        connections.removeValue(forKey: key)
        guard let id = requestByConnection.removeValue(forKey: key) else { return }
        replies.removeValue(forKey: id)
        queue.removeAll { $0.id == id }
        if queue.isEmpty { onQueueEmptied?() }
    }

    private func route(_ request: HTTPRequest, on http: HTTPConnection) {
        // Refuse anything a web page could send: browsers always add Origin, and DNS rebinding changes Host.
        let host = (request.header("host") ?? "").lowercased()
        guard request.header("origin") == nil,
              host.hasPrefix("127.0.0.1") || host.hasPrefix("localhost")
        else {
            http.respond(403, ["error": "forbidden"])
            return
        }

        if request.method == "GET" && request.path == "/v1/health" {
            http.respond(200, ["ok": true, "app": "Notchcraft"])
            return
        }

        guard AgentToken.matches(request.header("authorization"), token: token) else {
            http.respond(401, ["error": "unauthorized"])
            return
        }
        guard request.method == "POST" else {
            http.respond(405, ["error": "method not allowed"])
            return
        }

        switch request.path {
        case "/v1/ask":
            guard let body = request.jsonObject,
                  let title = body["title"] as? String,
                  !title.trimmingCharacters(in: .whitespaces).isEmpty
            else {
                http.respond(400, ["error": "title is required"])
                return
            }
            let agentRequest = AgentRequest(
                source: body["source"] as? String ?? "Agent",
                title: title,
                detail: String((body["detail"] as? String ?? "").prefix(4000)),
                cwd: body["cwd"] as? String
            )
            let timeout = (body["timeout"] as? NSNumber)?.doubleValue ?? Double(settings.agentTimeout)
            enqueue(agentRequest, on: http, timeout: timeout) { decision in
                http.respond(200, ["decision": decision.rawValue, "id": agentRequest.id.uuidString])
            }

        case "/v1/hooks/claude-code":
            guard let body = request.jsonObject else {
                http.respond(400, ["error": "invalid JSON"])
                return
            }
            let event = body["hook_event_name"] as? String ?? "PreToolUse"
            guard event == "PreToolUse" else {
                let project = (body["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
                switch event {
                case "Stop" where settings.agentDoneNotices:
                    onNotice?("Claude Code is done", project, "checkmark.circle.fill")
                case "Notification":
                    onNotice?("Claude Code", body["message"] as? String ?? project, "bubble.left.fill")
                default:
                    break
                }
                http.respond(200, [:])
                return
            }
            let agentRequest = ClaudeCodeHook.request(from: body)
            enqueue(agentRequest, on: http, timeout: Double(settings.agentTimeout)) { decision in
                http.respond(200, ClaudeCodeHook.response(for: decision))
            }

        case "/v1/hooks/codex":
            // Codex calls its `notify` program with a JSON payload when a turn finishes.
            let body = request.jsonObject ?? [:]
            if (body["type"] as? String) == "agent-turn-complete", settings.agentDoneNotices {
                let message = (body["last-assistant-message"] as? String).map { String($0.prefix(140)) }
                onNotice?("Codex is done", message, "checkmark.circle.fill")
            }
            http.respond(200, ["ok": true])

        case "/v1/activity":
            // Any app, script or Shortcut can start, update or end a live activity.
            guard let body = request.jsonObject else {
                http.respond(400, ["error": "send a JSON body with id and title"])
                return
            }
            if let error = onActivity?(body) {
                http.respond(400, ["error": error])
            } else {
                http.respond(200, ["ok": true])
            }

        case "/v1/notify":
            // Anything can show a notice: build scripts, cron jobs, other agents.
            guard let body = request.jsonObject, let title = body["title"] as? String, !title.isEmpty else {
                http.respond(400, ["error": "title is required"])
                return
            }
            onNotice?(String(title.prefix(80)), (body["detail"] as? String).map { String($0.prefix(160)) }, body["symbol"] as? String ?? "bell.fill")
            http.respond(200, ["ok": true])

        default:
            http.respond(404, ["error": "not found"])
        }
    }

    private func enqueue(_ request: AgentRequest, on http: HTTPConnection, timeout: Double, reply: @escaping (AgentDecision) -> Void) {
        let key = ObjectIdentifier(http)
        queue.append(request)
        requestByConnection[key] = request.id
        replies[request.id] = { [weak self] decision in
            self?.requestByConnection.removeValue(forKey: key)
            reply(decision)
        }
        onNewRequest?(request)

        let seconds = min(3600, max(5, timeout))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.decide(request.id, .timeout)
        }
    }
}

// MARK: - Claude Code

/// Maps Claude Code's PreToolUse hook to a Notchcraft request and back.
/// If you don't answer in time, Notchcraft replies "ask", so Claude Code falls back to its own prompt.
enum ClaudeCodeHook {
    static func request(from body: [String: Any]) -> AgentRequest {
        let tool = body["tool_name"] as? String ?? "Tool"
        let input = body["tool_input"] as? [String: Any] ?? [:]

        let detail: String
        if let command = input["command"] as? String {
            detail = command
        } else if let path = input["file_path"] as? String {
            detail = path
        } else if let url = input["url"] as? String {
            detail = url
        } else if let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys]),
                  let text = String(data: data, encoding: .utf8) {
            detail = text
        } else {
            detail = ""
        }

        let title: String
        if let description = input["description"] as? String, !description.isEmpty {
            title = "\(tool): \(description)"
        } else {
            title = "\(tool) wants to run"
        }

        return AgentRequest(source: "Claude Code", title: title, detail: String(detail.prefix(4000)), cwd: body["cwd"] as? String)
    }

    static func response(for decision: AgentDecision) -> [String: Any] {
        let (value, reason): (String, String) = switch decision {
        case .allow: ("allow", "Approved in Notchcraft")
        case .deny: ("deny", "Denied in Notchcraft")
        case .timeout: ("ask", "No answer in Notchcraft, asking in the terminal")
        }
        return [
            "hookSpecificOutput": [
                "hookEventName": "PreToolUse",
                "permissionDecision": value,
                "permissionDecisionReason": reason
            ]
        ]
    }
}

// MARK: - Token

enum AgentToken {
    static var url: URL { AppPaths.support.appendingPathComponent("agent-token") }

    static func loadOrCreate() -> String {
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.count >= 32 { return token }
        }
        return regenerate()
    }

    @discardableResult
    static func regenerate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = status == errSecSuccess
            ? bytes.map { String(format: "%02x", $0) }.joined()
            : (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        let manager = FileManager.default
        manager.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return token
    }

    /// Constant-time comparison of a `Bearer` header against the token.
    static func matches(_ header: String?, token: String) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let given = Array(header.dropFirst("Bearer ".count).utf8)
        let expected = Array(token.utf8)
        guard given.count == expected.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<given.count { difference |= given[index] ^ expected[index] }
        return difference == 0
    }
}

// MARK: - Minimal HTTP/1.1

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? { headers[name.lowercased()] }

    var jsonObject: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }

    /// Returns nil until the whole request (headers and body) has arrived.
    static func parse(_ buffer: Data) -> HTTPRequest? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[buffer.startIndex..<headerEnd.lowerBound], encoding: .utf8)
        else { return nil }

        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let length = max(0, Int(headers["content-length"] ?? "0") ?? 0)
        let bodyStart = headerEnd.upperBound
        guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { return nil }
        let bodyEnd = buffer.index(bodyStart, offsetBy: length)

        var path = String(requestLine[1])
        if let query = path.firstIndex(of: "?") { path = String(path[..<query]) }

        return HTTPRequest(
            method: String(requestLine[0]).uppercased(),
            path: path,
            headers: headers,
            body: Data(buffer[bodyStart..<bodyEnd])
        )
    }
}

@MainActor
final class HTTPConnection {
    var onRequest: ((HTTPRequest) -> Void)?
    var onClose: (() -> Void)?

    private let connection: NWConnection
    private var buffer = Data()
    private var handled = false
    private var responded = false
    private var finished = false

    init(connection: NWConnection) {
        self.connection = connection
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.finish()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            let failed = error != nil
            MainActor.assumeIsolated {
                self?.received(data, isComplete: isComplete, failed: failed)
            }
        }
    }

    private func received(_ data: Data?, isComplete: Bool, failed: Bool) {
        if !handled {
            if let data { buffer.append(data) }
            if let request = HTTPRequest.parse(buffer) {
                handled = true
                onRequest?(request)
            } else if buffer.count > 2_000_000 {
                respond(413, ["error": "request too large"])
                return
            }
        }
        if isComplete || failed {
            cancel()
            return
        }
        // Keep reading so a client that hangs up while waiting is noticed.
        receive()
    }

    func respond(_ status: Int, _ json: [String: Any]) {
        guard !responded, !finished else { return }
        responded = true
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        let reasons = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                       404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large"]
        let head = "HTTP/1.1 \(status) \(reasons[status] ?? "OK")\r\n"
            + "Content-Type: application/json\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n\r\n"
        var output = Data(head.utf8)
        output.append(body)
        connection.send(content: output, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        })
    }

    func cancel() {
        connection.cancel()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        let close = onClose
        onClose = nil
        onRequest = nil
        close?()
    }
}
