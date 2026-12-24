import Foundation
import Security

/// Claude, for the meeting copilot's answers and notes. The key is the person's own Anthropic API
/// key, kept in the macOS Keychain; only text (never audio) is sent, and only when a key is set.
enum ClaudeClient {
    /// Fast, for answers while someone is waiting.
    static let quickModel = "claude-haiku-5-5"
    /// Careful, for notes, briefs and questions across meetings.
    static let carefulModel = "claude-sonnet-5-5"

    enum Failure: LocalizedError {
        case noKey
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .noKey: "Add your Anthropic API key in Settings › Meetings"
            case .http(let code, let message): "Claude answered \(code): \(message)"
            }
        }
    }

    static var hasKey: Bool { key != nil }

    /// One reply, streamed: `onText` gets the text so far as it arrives, and the whole reply returns.
    static func ask(
        system: String,
        prompt: String,
        model: String = quickModel,
        maxTokens: Int = 600,
        onText: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        guard let key else { throw Failure.noKey }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var text = ""
            for try await line in bytes.lines { text += line }
            let message = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? text
            throw Failure.http(status, String(message.prefix(200)))
        }
        var reply = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data: "),
                  let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  let text = delta["text"] as? String
            else { continue }
            reply += text
            if let onText {
                let soFar = reply
                await onText(soFar)
            }
        }
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Keychain

    private static let service = "app.macisland.anthropic"
    private static let account = "api-key"

    static var key: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    static func setKey(_ value: String?) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
