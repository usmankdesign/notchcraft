import AppKit
import UniformTypeIdentifiers

/// Spotlight in the notch: files, folders and apps from the Mac's own Spotlight index, the same one
/// ⌘Space uses. Nothing is indexed by MacIsland and nothing leaves the Mac.
///
/// Type to search, ↑↓ to move, Return to open, ⌘Return to show in Finder, Tab on a folder to search
/// inside it, and ⌫ on an empty field to leave the folder.
@MainActor
final class SpotlightSearch: ObservableObject {
    struct Result: Identifiable, Equatable {
        var id: URL { url }
        let url: URL
        let name: String
        let kind: String
        let size: Int64?
        let date: Date?
        let folder: String
        let isFolder: Bool
        let isApp: Bool

        var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    }

    @Published var query = "" { didSet { if query != oldValue { schedule() } } }
    /// The folder being searched after Tab, or nil for the whole Mac.
    @Published var scope: Result? { didSet { if scope != oldValue { schedule() } } }
    @Published private(set) var rows: [Result] = []
    @Published private(set) var apps: [Result] = []
    @Published private(set) var isSearching = false
    @Published var selection = 0

    private var metadataQuery: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var debounce: Task<Void, Never>?

    /// The best match, which the field completes inline and Return opens.
    var topHit: Result? { rows.indices.contains(selection) ? rows[selection] : rows.first }

    /// What the field shows after the typed text: the rest of the top hit's name, when it starts
    /// with what was typed, as Spotlight does.
    var completion: String {
        guard let hit = rows.first, !query.isEmpty, selection == 0,
              hit.name.lowercased().hasPrefix(query.lowercased()) else { return "" }
        return String(hit.name.dropFirst(query.count))
    }

    func reset() {
        stop()
        query = ""
        scope = nil
        rows = []
        apps = []
        selection = 0
    }

    // MARK: Keys

    func move(_ offset: Int) {
        guard !rows.isEmpty else { return }
        selection = min(max(0, selection + offset), rows.count - 1)
    }

    /// Opens the selected result. Returns false when there was nothing to open.
    @discardableResult
    func openSelected(reveal: Bool = false) -> Bool {
        guard let hit = topHit else { return false }
        open(hit, reveal: reveal)
        return true
    }

    func open(_ result: Result, reveal: Bool = false) {
        if reveal {
            NSWorkspace.shared.activateFileViewerSelecting([result.url])
        } else if result.isApp {
            NSWorkspace.shared.openApplication(at: result.url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(result.url)
        }
    }

    /// Tab on a folder searches inside it. Returns false when the selection isn't a folder.
    @discardableResult
    func enterSelectedFolder() -> Bool {
        guard let hit = topHit, hit.isFolder, !hit.isApp else { return false }
        scope = hit
        query = ""
        return true
    }

    /// ⌫ on an empty field leaves the folder.
    @discardableResult
    func leaveScope() -> Bool {
        guard query.isEmpty, scope != nil else { return false }
        scope = nil
        return true
    }

    /// The app that opens a result, for the icon on the right of the field, as in Spotlight.
    func opener(for result: Result) -> NSImage? {
        if result.isApp { return result.icon }
        if result.isFolder { return NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app") }
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: result.url) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    // MARK: Searching

    private func schedule() {
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    private func stop() {
        debounce?.cancel()
        metadataQuery?.stop()
        metadataQuery = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        isSearching = false
    }

    private func run() {
        stop()
        let words = query.split(separator: " ").map(String.init).filter { !$0.isEmpty }

        // Inside a folder with nothing typed: what the folder holds, newest first.
        if words.isEmpty {
            apps = []
            if let scope {
                rows = Self.contents(of: scope.url)
            } else {
                rows = []
            }
            selection = 0
            return
        }

        let query = NSMetadataQuery()
        let predicates = words.map { word in
            NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(word)*")
        }
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        // The standard whole-Mac scope never throws; results outside your files and apps, or outside
        // the folder you tabbed into, are filtered out in collect. (Folder scopes made
        // NSMetadataQuery raise on this Mac.)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        query.notificationBatchingInterval = 0.15

        let typed = words.joined(separator: " ").lowercased()
        let finish: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.collect(from: query, typed: typed) }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main, using: finish))
        observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryGatheringProgress, object: query, queue: .main, using: finish))
        metadataQuery = query
        isSearching = true
        query.start()
    }

    private func collect(from query: NSMetadataQuery, typed: String) {
        guard query === metadataQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }
        var found: [Result] = []
        let count = min(query.resultCount, 400)
        for index in 0..<count {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  let result = Self.result(for: URL(fileURLWithPath: path), item: item)
            else { continue }
            guard Self.isWanted(path) else { continue }
            if let folder = scope?.url.path, !path.hasPrefix(folder + "/") { continue }
            found.append(result)
        }
        if !query.isGathering { isSearching = false }

        // Best first: names that start with what was typed, then names with a word that does,
        // then everything else; apps before folders before files; newest first within each.
        func rank(_ result: Result) -> Int {
            let name = result.name.lowercased()
            var score = 0
            if name == typed { score += 1000 }
            if name.hasPrefix(typed) { score += 500 }
            else if name.split(whereSeparator: { " _-.".contains($0) }).contains(where: { $0.hasPrefix(typed) }) { score += 250 }
            if result.isApp { score += 120 }
            if result.isFolder { score += 60 }
            return score
        }
        let ranked = found.enumerated()
            .sorted { lhs, rhs in
                let a = rank(lhs.element), b = rank(rhs.element)
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .map(\.element)

        let matchedApps = ranked.filter(\.isApp)
        apps = Array(matchedApps.prefix(6))
        var list = ranked.filter { !$0.isApp }
        // An app that matches best leads the list too, so Return opens it like Spotlight.
        if let first = ranked.first, first.isApp { list.insert(first, at: 0) }
        rows = Array(list.prefix(40))
        if selection >= rows.count { selection = 0 }
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// Your own files, your apps and external drives; not system files, caches or app internals.
    private static func isWanted(_ path: String) -> Bool {
        let allowed = path.hasPrefix(home + "/")
            || path.hasPrefix("/Applications/")
            || path.hasPrefix("/System/Applications/")
            || path.hasPrefix("/System/Library/CoreServices/Applications/")
            || path.hasPrefix("/Volumes/")
        guard allowed else { return false }
        if path.contains("/.") || path.contains(".app/") { return false }
        if path.hasPrefix(home + "/Library/") { return false }
        return true
    }

    private static func result(for url: URL, item: NSMetadataItem? = nil) -> Result? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .localizedNameKey, .localizedTypeDescriptionKey])
        let isApp = url.pathExtension == "app"
        let isFolder = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
        var name = (item?.value(forAttribute: NSMetadataItemDisplayNameKey) as? String) ?? values?.localizedName ?? url.lastPathComponent
        if isApp, name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let kind = (item?.value(forAttribute: "kMDItemKind") as? String) ?? values?.localizedTypeDescription ?? (isFolder ? "Folder" : "Document")
        let size = (item?.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? values?.fileSize.map(Int64.init)
        let date = (item?.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date) ?? values?.contentModificationDate
        let folder = FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)
        return Result(url: url, name: name, kind: kind, size: isFolder || isApp ? nil : size, date: date, folder: folder, isFolder: isFolder, isApp: isApp)
    }

    private static func contents(of folder: URL) -> [Result] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .compactMap { result(for: $0) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(40)
            .map { $0 }
    }

    // MARK: Text

    static func subtitle(for result: Result) -> String {
        var parts: [String] = []
        if result.isApp {
            parts.append("Application")
        } else if !result.isFolder {
            parts.append(result.kind)
            if let size = result.size { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        }
        if let date = result.date { parts.append(relative(date)) }
        return parts.joined(separator: " · ")
    }

    static func relative(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today, \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday, \(time)" }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
