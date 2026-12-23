import AppKit

/// Keeps Notchcraft up to date without reinstalling: it compares the commit this build came from with
/// the newest one on GitHub, and Update builds the new version on this Mac and swaps it in place.
/// Settings live outside the app, and the local signing certificate keeps permissions, so both stay.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case updating
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?

    var onAvailable: ((String) -> Void)?

    /// The commit this build was made from, written into Info.plist by the build script.
    var currentCommit: String? {
        Bundle.main.object(forInfoDictionaryKey: "NotchcraftCommit") as? String
    }

    private var timer: Timer?
    private var announced: String?

    func start() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.check(quietly: true)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check(quietly: true) }
        }
    }

    func check(quietly: Bool = false) {
        guard state != .updating else { return }
        if !quietly { state = .checking }
        Task { @MainActor in
            let latest = await Self.latestCommit()
            lastChecked = Date()
            guard let latest else {
                if !quietly { state = .failed("Couldn't reach GitHub") }
                return
            }
            if let current = currentCommit, current == latest {
                state = .upToDate
            } else {
                state = .available(latest)
                if announced != latest {
                    announced = latest
                    onAvailable?(latest)
                }
            }
        }
    }

    /// Runs the updater that ships inside the app. It builds while Notchcraft keeps running,
    /// then quits it, swaps the new app in and opens it again; progress shows in the notch.
    func update() {
        guard let script = Bundle.main.path(forResource: "update", ofType: "sh") else {
            state = .failed("This build has no updater; run Fix Notchcraft once")
            return
        }
        state = .updating
        let pid = ProcessInfo.processInfo.processIdentifier
        let quoted = script.replacingOccurrences(of: "'", with: "'\\''")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // nohup and & so the updater keeps going after it quits this app.
        process.arguments = ["-c", "nohup /bin/bash '\(quoted)' \(pid) >/dev/null 2>&1 &"]
        do { try process.run() } catch {
            state = .failed(error.localizedDescription)
        }
    }

    nonisolated private static func latestCommit() async -> String? {
        guard let url = URL(string: "https://api.github.com/repos/usmankdesign/notchcraft/commits/main") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Notchcraft", forHTTPHeaderField: "User-Agent")
        guard let reply = try? await URLSession.shared.data(for: request),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any]
        else { return nil }
        return json["sha"] as? String
    }
}
