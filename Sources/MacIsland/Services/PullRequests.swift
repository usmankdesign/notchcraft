import AppKit
import Combine
import Foundation
import Security

/// Pull requests and merge requests from GitHub, GitLab and Bitbucket: the ones waiting for your
/// review, your own, and the pipelines running on yours. Each service uses a personal access token
/// you paste in Settings, kept in the macOS Keychain.
@MainActor
final class PullRequests: ObservableObject {
    enum Provider: String, CaseIterable, Identifiable, Sendable {
        case github, gitlab, bitbucket
        var id: String { rawValue }
        var title: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            case .bitbucket: "Bitbucket"
            }
        }
        var tokenHint: String {
            switch self {
            case .github: "A fine-grained or classic token with read access to pull requests and checks."
            case .gitlab: "A personal access token with the read_api scope."
            case .bitbucket: "Your username and an app password with read access, as username:app-password."
            }
        }
    }

    enum CIState: String, Sendable {
        case none, running, passing, failing
        var symbol: String {
            switch self {
            case .none: "circle.dashed"
            case .running: "clock.arrow.circlepath"
            case .passing: "checkmark.circle.fill"
            case .failing: "xmark.circle.fill"
            }
        }
        var title: String {
            switch self {
            case .none: "No checks"
            case .running: "Running"
            case .passing: "Passed"
            case .failing: "Failed"
            }
        }
    }

    struct Item: Identifiable, Equatable, Sendable {
        var id: String { "\(provider.rawValue):\(repo)#\(number)" }
        let provider: Provider
        let repo: String
        let number: Int
        let title: String
        let author: String
        let url: URL?
        let branch: String?
        let isMine: Bool
        let updated: Date?
        var ci: CIState
    }

    @Published private(set) var toReview: [Item] = []
    @Published private(set) var mine: [Item] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errors: [Provider: String] = [:]
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var connected: Set<Provider> = []

    var onNotice: ((String, String?, String, NoticeCenter.NoticeTint, URL?) -> Void)?

    private let settings: SettingsStore
    private var timer: Timer?

    var pipelines: [Item] { mine.filter { $0.ci != .none } }
    var running: Int { mine.filter { $0.ci == .running }.count }

    init(settings: SettingsStore) {
        self.settings = settings
        connected = Set(Provider.allCases.filter { Self.token(for: $0) != nil })
    }

    func start() {
        guard !connected.isEmpty else { return }
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func setToken(_ value: String?, for provider: Provider) {
        Keychain.set(value, service: "app.macisland.git", account: provider.rawValue)
        connected = Set(Provider.allCases.filter { Self.token(for: $0) != nil })
        if connected.isEmpty {
            timer?.invalidate()
            toReview = []
            mine = []
        } else {
            start()
        }
    }

    nonisolated static func token(for provider: Provider) -> String? {
        Keychain.get(service: "app.macisland.git", account: provider.rawValue)
    }

    func refresh() {
        guard !isLoading, !connected.isEmpty else { return }
        isLoading = true
        let host = settings.gitLabHost
        let providers = connected
        let previous = Dictionary(mine.map { ($0.id, $0.ci) }, uniquingKeysWith: { a, _ in a })
        Task {
            var review: [Item] = []
            var own: [Item] = []
            var problems: [Provider: String] = [:]
            for provider in Provider.allCases where providers.contains(provider) {
                guard let token = Self.token(for: provider) else { continue }
                do {
                    let result: ([Item], [Item])
                    switch provider {
                    case .github: result = try await Self.github(token: token)
                    case .gitlab: result = try await Self.gitlab(token: token, host: host)
                    case .bitbucket: result = try await Self.bitbucket(token: token)
                    }
                    review += result.0
                    own += result.1
                } catch {
                    problems[provider] = error.localizedDescription
                }
            }
            let byDate: (Item, Item) -> Bool = { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
            self.toReview = review.sorted(by: byDate)
            self.mine = own.sorted(by: byDate)
            self.errors = problems
            self.isLoading = false
            self.lastRefresh = Date()
            self.announce(previous: previous)
        }
    }

    private func announce(previous: [String: CIState]) {
        guard settings.codeAlerts else { return }
        for item in mine where previous[item.id] == .running && (item.ci == .passing || item.ci == .failing) {
            let passed = item.ci == .passing
            onNotice?(passed ? "Checks passed" : "Checks failed", "\(item.repo) #\(item.number) · \(item.title)",
                      passed ? "checkmark.circle.fill" : "xmark.circle.fill", passed ? .mint : .red, item.url)
        }
    }

    // MARK: GitHub

    nonisolated private static func github(token: String) async throws -> ([Item], [Item]) {
        func get(_ path: String) async throws -> Any {
            var request = URLRequest(url: URL(string: "https://api.github.com" + path)!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            return try await fetch(request)
        }
        func items(_ query: String, mine: Bool) async throws -> [Item] {
            let escaped = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
            let object = try await get("/search/issues?q=\(escaped)&per_page=20&sort=updated")
            let list = (object as? [String: Any])?["items"] as? [[String: Any]] ?? []
            return list.compactMap { entry in
                guard let number = entry["number"] as? Int, let title = entry["title"] as? String,
                      let repoURL = entry["repository_url"] as? String else { return nil }
                let repo = repoURL.components(separatedBy: "/repos/").last ?? repoURL
                let author = (entry["user"] as? [String: Any])?["login"] as? String ?? ""
                return Item(provider: .github, repo: repo, number: number, title: title, author: author,
                            url: (entry["html_url"] as? String).flatMap(URL.init(string:)), branch: nil, isMine: mine,
                            updated: (entry["updated_at"] as? String).flatMap(CodingSessions.parseDate), ci: .none)
            }
        }
        let review = try await items("is:pr is:open review-requested:@me archived:false", mine: false)
        var own = try await items("is:pr is:open author:@me archived:false", mine: true)
        for index in own.indices.prefix(10) {
            let item = own[index]
            guard let pull = try? await get("/repos/\(item.repo)/pulls/\(item.number)") as? [String: Any],
                  let head = pull["head"] as? [String: Any], let sha = head["sha"] as? String else { continue }
            let runs = (try? await get("/repos/\(item.repo)/commits/\(sha)/check-runs?per_page=50")) as? [String: Any]
            let states = (runs?["check_runs"] as? [[String: Any]] ?? []).map { run -> CIState in
                if run["status"] as? String != "completed" { return .running }
                switch (run["conclusion"] as? String) ?? "" {
                case "failure", "cancelled", "timed_out", "action_required": return .failing
                default: return .passing
                }
            }
            own[index] = Item(provider: .github, repo: item.repo, number: item.number, title: item.title, author: item.author,
                              url: item.url, branch: head["ref"] as? String, isMine: true, updated: item.updated, ci: summarize(states))
        }
        return (review, own)
    }

    // MARK: GitLab

    nonisolated private static func gitlab(token: String, host: String) async throws -> ([Item], [Item]) {
        let base = "https://" + host.replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/v4"
        func get(_ path: String) async throws -> Any {
            guard let url = URL(string: base + path) else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
            return try await fetch(request)
        }
        guard let user = try await get("/user") as? [String: Any], let username = user["username"] as? String else { throw URLError(.userAuthenticationRequired) }
        func items(_ query: String, mine: Bool) async throws -> [Item] {
            let list = try await get("/merge_requests?state=opened&per_page=20&order_by=updated_at&\(query)") as? [[String: Any]] ?? []
            var result: [Item] = []
            for entry in list {
                guard let iid = entry["iid"] as? Int, let title = entry["title"] as? String else { continue }
                let reference = (entry["references"] as? [String: Any])?["full"] as? String ?? ""
                let repo = reference.components(separatedBy: "!").first ?? reference
                var ci = CIState.none
                if mine, let project = entry["project_id"] as? Int,
                   let detail = try? await get("/projects/\(project)/merge_requests/\(iid)") as? [String: Any],
                   let pipeline = detail["head_pipeline"] as? [String: Any] {
                    switch (pipeline["status"] as? String) ?? "" {
                    case "running", "pending", "created", "preparing", "waiting_for_resource": ci = .running
                    case "failed", "canceled": ci = .failing
                    case "success", "skipped", "manual": ci = .passing
                    default: ci = .none
                    }
                }
                let author = (entry["author"] as? [String: Any])?["username"] as? String ?? ""
                result.append(Item(provider: .gitlab, repo: repo, number: iid, title: title, author: author,
                                   url: (entry["web_url"] as? String).flatMap(URL.init(string:)), branch: entry["source_branch"] as? String,
                                   isMine: mine, updated: (entry["updated_at"] as? String).flatMap(CodingSessions.parseDate), ci: ci))
            }
            return result
        }
        let review = try await items("scope=all&reviewer_username=\(username)", mine: false)
        let own = try await items("scope=created_by_me", mine: true)
        return (review, own)
    }

    // MARK: Bitbucket

    nonisolated private static func bitbucket(token: String) async throws -> ([Item], [Item]) {
        let credentials = Data(token.utf8).base64EncodedString()
        func get(_ url: String) async throws -> Any {
            guard let url = URL(string: url) else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
            return try await fetch(request)
        }
        guard let user = try await get("https://api.bitbucket.org/2.0/user") as? [String: Any],
              let uuid = user["uuid"] as? String else { throw URLError(.userAuthenticationRequired) }
        let selector = uuid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uuid
        let page = try await get("https://api.bitbucket.org/2.0/pullrequests/\(selector)?state=OPEN&pagelen=20") as? [String: Any]
        var own: [Item] = []
        for entry in page?["values"] as? [[String: Any]] ?? [] {
            guard let number = entry["id"] as? Int, let title = entry["title"] as? String else { continue }
            let destination = entry["destination"] as? [String: Any]
            let repo = (destination?["repository"] as? [String: Any])?["full_name"] as? String ?? ""
            let source = entry["source"] as? [String: Any]
            let hash = (source?["commit"] as? [String: Any])?["hash"] as? String
            var ci = CIState.none
            if let hash, !repo.isEmpty,
               let statuses = try? await get("https://api.bitbucket.org/2.0/repositories/\(repo)/commit/\(hash)/statuses") as? [String: Any] {
                ci = summarize((statuses["values"] as? [[String: Any]] ?? []).map { status -> CIState in
                    switch (status["state"] as? String) ?? "" {
                    case "INPROGRESS": .running
                    case "FAILED", "STOPPED": .failing
                    default: .passing
                    }
                })
            }
            let link = ((entry["links"] as? [String: Any])?["html"] as? [String: Any])?["href"] as? String
            let author = (entry["author"] as? [String: Any])?["display_name"] as? String ?? ""
            own.append(Item(provider: .bitbucket, repo: repo, number: number, title: title, author: author, url: link.flatMap(URL.init(string:)),
                            branch: (source?["branch"] as? [String: Any])?["name"] as? String, isMine: true,
                            updated: (entry["updated_on"] as? String).flatMap(CodingSessions.parseDate), ci: ci))
        }
        // Bitbucket has no one place that lists every pull request waiting for your review.
        return ([], own)
    }

    // MARK: Helpers

    nonisolated private static func summarize(_ states: [CIState]) -> CIState {
        if states.isEmpty { return .none }
        if states.contains(.running) { return .running }
        if states.contains(.failing) { return .failing }
        return .passing
    }

    nonisolated private static func fetch(_ request: URLRequest) async throws -> Any {
        var request = request
        request.timeoutInterval = 20
        request.setValue("MacIsland", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "MacIsland", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey:
                http.statusCode == 401 || http.statusCode == 403 ? "The token was refused. Check it in Settings › Pull Requests." : "The server answered \(http.statusCode)."])
        }
        return try JSONSerialization.jsonObject(with: data)
    }
}

/// Small helpers for secrets kept in the macOS Keychain.
enum Keychain {
    static func get(service: String, account: String) -> String? {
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

    static func set(_ value: String?, service: String, account: String) {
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
