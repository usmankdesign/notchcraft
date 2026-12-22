import AppKit
import SQLite3

/// Shows every app's notifications in the notch, like the Dynamic Island: WhatsApp, Messages, Mail,
/// Slack, Calendar, anything that posts to Notification Center.
///
/// macOS keeps delivered notifications in a local database. With Full Disk Access, Notchcraft reads
/// new rows from it every couple of seconds. Nothing is sent anywhere and nothing is written back.
@MainActor
final class NotificationMirror: ObservableObject {
    struct Item: Equatable {
        let id: Int64
        let bundleID: String
        let title: String
        let subtitle: String?
        let body: String?
    }

    @Published private(set) var hasAccess = false
    var onNotification: ((Item) -> Void)?

    private let settings: SettingsStore
    private var timer: Timer?
    private var lastID: Int64 = 0
    private var primed = false

    init(settings: SettingsStore) {
        self.settings = settings
    }

    nonisolated static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    }

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// A made-up notification so the banner can be previewed from Settings.
    func showSample() {
        onNotification?(Item(id: -1, bundleID: "com.apple.MobileSMS", title: "Notchcraft", subtitle: nil, body: "This is how notifications from every app look in the notch."))
    }

    /// Apps that have notifications in the database, newest first, for the per-app switches in Settings.
    func knownApps() async -> [String] {
        await Task.detached { () -> [String] in
            var db: OpaquePointer?
            guard sqlite3_open_v2(Self.databaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
            defer { sqlite3_close(db) }
            var statement: OpaquePointer?
            let query = "SELECT a.identifier FROM record r JOIN app a ON a.app_id = r.app_id GROUP BY a.identifier ORDER BY MAX(r.rec_id) DESC LIMIT 60"
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            var result: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let text = sqlite3_column_text(statement, 0) {
                    let bundle = String(cString: text)
                    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil { result.append(bundle) }
                }
            }
            return result
        }.value
    }

    private func poll() {
        guard settings.appNotifications else { return }
        let after = lastID
        let first = !primed
        Task.detached {
            let result = Self.read(after: after)
            await MainActor.run {
                self.hasAccess = result != nil
                guard let rows = result else { return }
                if let maxID = rows.map(\.id).max() { self.lastID = max(self.lastID, maxID) }
                // On the first read, only learn where the list ends: old notifications stay quiet.
                if first {
                    self.primed = true
                    if rows.isEmpty, let newest = Self.newestID() { self.lastID = newest }
                    return
                }
                for item in rows.sorted(by: { $0.id < $1.id }).suffix(3) where self.shouldShow(item) {
                    self.onNotification?(item)
                }
            }
        }
    }

    private func shouldShow(_ item: Item) -> Bool {
        if item.bundleID == Bundle.main.bundleIdentifier { return false }
        if settings.mutedNotificationApps.contains(item.bundleID) { return false }
        return !item.title.isEmpty || item.body?.isEmpty == false
    }

    nonisolated static func newestID() -> Int64? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT MAX(rec_id) FROM record", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(statement, 0)
    }

    /// New notifications after a row id, or nil when the database can't be opened (no Full Disk Access).
    nonisolated static func read(after lastID: Int64) -> [Item]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let query = lastID == 0
            ? "SELECT r.rec_id, a.identifier, r.data FROM record r JOIN app a ON a.app_id = r.app_id ORDER BY r.rec_id DESC LIMIT 1"
            : "SELECT r.rec_id, a.identifier, r.data FROM record r JOIN app a ON a.app_id = r.app_id WHERE r.rec_id > ? ORDER BY r.rec_id ASC LIMIT 20"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        if lastID != 0 { sqlite3_bind_int64(statement, 1, lastID) }

        var items: [Item] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)
            let bundle = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            var title = "", subtitle: String?, body: String?
            if let blob = sqlite3_column_blob(statement, 2) {
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 2)))
                if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let request = plist["req"] as? [String: Any] {
                    title = request["titl"] as? String ?? ""
                    subtitle = request["subt"] as? String
                    body = request["body"] as? String
                }
            }
            items.append(Item(id: id, bundleID: bundle, title: title, subtitle: subtitle, body: body))
        }
        return items
    }
}
