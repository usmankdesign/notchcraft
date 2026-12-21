import Combine
import AppKit
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Codable, Equatable {
    let id: UUID
    let bookmark: Data
    let name: String
    let addedAt: Date
}

/// Files parked on the notch. Items are bookmarks, so they keep working if a file is moved or renamed,
/// and the shelf survives relaunches.
@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []

    private let settings: SettingsStore
    private var storeURL: URL { AppPaths.support.appendingPathComponent("shelf.json") }

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data)
        else { return }
        items = decoded.filter { url(for: $0) != nil }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    func url(for item: ShelfItem) -> URL? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: item.bookmark,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    var urls: [URL] { items.compactMap(url(for:)) }

    func add(_ newURLs: [URL]) {
        guard !newURLs.isEmpty else { return }
        var list = items
        for raw in newURLs {
            let url = raw.standardizedFileURL
            list.removeAll { self.url(for: $0)?.standardizedFileURL == url }
            guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { continue }
            list.append(ShelfItem(id: UUID(), bookmark: bookmark, name: url.lastPathComponent, addedAt: Date()))
        }
        let limit = max(1, settings.shelfLimit)
        if list.count > limit { list.removeFirst(list.count - limit) }
        items = list
        save()
    }

    func add(providers: [NSItemProvider], completion: @escaping () -> Void) {
        let collected = LockedBox<[URL]>([])
        let group = DispatchGroup()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collected.mutate { $0.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            let urls = collected.current
            MainActor.assumeIsolated {
                self?.add(urls)
                completion()
            }
        }
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    // MARK: Actions

    func open(_ item: ShelfItem) {
        if let url = url(for: item) { NSWorkspace.shared.open(url) }
    }

    func reveal(_ item: ShelfItem) {
        if let url = url(for: item) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func quickLook(_ items: [ShelfItem]) {
        QuickLook.shared.show(items.compactMap(url(for:)))
    }

    func airDrop(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:))
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        service.perform(withItems: urls)
    }

    func copy(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:)) as [NSURL]
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
    }
}
