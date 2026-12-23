import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Codable, Equatable {
    let id: UUID
    let bookmark: Data
    let name: String
    let addedAt: Date
    var isPinned: Bool

    init(id: UUID = UUID(), bookmark: Data, name: String, addedAt: Date = Date(), isPinned: Bool = false) {
        self.id = id
        self.bookmark = bookmark
        self.name = name
        self.addedAt = addedAt
        self.isPinned = isPinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        bookmark = try container.decode(Data.self, forKey: .bookmark)
        name = try container.decode(String.self, forKey: .name)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

/// Files parked on the notch. Items are bookmarks, so they keep working if a file is moved or renamed,
/// and the shelf survives relaunches. Pinned items stay until you remove them; others can expire.
@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var busyItemIDs: Set<UUID> = []

    var onNotice: ((String, String?, String) -> Void)?

    private let settings: SettingsStore
    private var storeURL: URL { AppPaths.support.appendingPathComponent("shelf.json") }
    private var expiryTimer: Timer?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func load() {
        if let data = try? Data(contentsOf: storeURL),
           let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            items = decoded.filter { url(for: $0) != nil }
        }
        pruneExpired()
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pruneExpired() }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func pruneExpired() {
        let hours = settings.shelfExpiryHours
        guard hours > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(hours) * 3600)
        let kept = items.filter { $0.isPinned || $0.addedAt > cutoff }
        if kept.count != items.count {
            items = kept
            save()
        }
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
            let wasPinned = list.first(where: { self.url(for: $0)?.standardizedFileURL == url })?.isPinned ?? false
            list.removeAll { self.url(for: $0)?.standardizedFileURL == url }
            guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { continue }
            list.append(ShelfItem(bookmark: bookmark, name: url.lastPathComponent, isPinned: wasPinned))
        }
        let limit = max(1, settings.shelfLimit)
        while list.count > limit, let index = list.firstIndex(where: { !$0.isPinned }) {
            list.remove(at: index)
        }
        items = list
        save()
    }

    static func loadURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let collected = LockedBox<[URL]>([])
        let group = DispatchGroup()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collected.mutate { $0.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            completion(collected.current)
        }
    }

    func add(providers: [NSItemProvider], completion: @escaping () -> Void) {
        Self.loadURLs(from: providers) { [weak self] urls in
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

    func togglePin(_ item: ShelfItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
        save()
    }

    func clear() {
        items.removeAll { !$0.isPinned }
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
        airDrop(urls: items.compactMap(url(for:)))
    }

    func airDrop(urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        let delegate = AirDropDelegate { [weak self] sent, failed in
            if sent {
                let what = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
                self?.onNotice?("Sent with AirDrop", what, "checkmark.circle.fill")
            } else if failed {
                self?.onNotice?("AirDrop didn't go through", nil, "exclamationmark.triangle.fill")
            }
            self?.airDropDelegate = nil
        }
        airDropDelegate = delegate
        service.delegate = delegate
        service.perform(withItems: urls)
    }

    private var airDropDelegate: AirDropDelegate?

    func copy(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:)) as [NSURL]
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
    }

    func targets(for item: ShelfItem) -> [ConvertTarget] {
        guard let url = url(for: item) else { return [] }
        return FileConverter.targets(for: url)
    }

    func convert(_ item: ShelfItem, to target: ConvertTarget) {
        guard let url = url(for: item) else { return }
        busyItemIDs.insert(item.id)
        Task { [weak self] in
            do {
                let output = try await FileConverter.convert(url, to: target)
                guard let self else { return }
                self.busyItemIDs.remove(item.id)
                self.add([output])
                self.onNotice?("Saved \(output.lastPathComponent)", abbreviatePath(output.deletingLastPathComponent().path), "checkmark.circle.fill")
            } catch {
                self?.busyItemIDs.remove(item.id)
                self?.onNotice?("Couldn't convert \(item.name)", error.localizedDescription, "exclamationmark.triangle.fill")
            }
        }
    }

    func zip(urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task { [weak self] in
            do {
                let output = try await FileConverter.zip(urls)
                self?.add([output])
                self?.onNotice?("Compressed \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")", output.lastPathComponent, "archivebox.fill")
            } catch {
                self?.onNotice?("Couldn't compress", error.localizedDescription, "exclamationmark.triangle.fill")
            }
        }
    }

    func combineImagesToPDF() {
        let images = urls.filter { UTType(filenameExtension: $0.pathExtension.lowercased())?.conforms(to: .image) == true }
        guard !images.isEmpty else { return }
        do {
            let output = try FileConverter.imagesToPDF(images)
            add([output])
            onNotice?("Made a PDF from \(images.count) images", output.lastPathComponent, "doc.richtext.fill")
        } catch {
            onNotice?("Couldn't make the PDF", error.localizedDescription, "exclamationmark.triangle.fill")
        }
    }

    var hasImages: Bool {
        urls.contains { UTType(filenameExtension: $0.pathExtension.lowercased())?.conforms(to: .image) == true }
    }
}


/// Reports how an AirDrop from the shelf ended, so the notch can say it was sent.
final class AirDropDelegate: NSObject, NSSharingServiceDelegate {
    private let done: (_ sent: Bool, _ failed: Bool) -> Void

    init(done: @escaping (_ sent: Bool, _ failed: Bool) -> Void) {
        self.done = done
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        DispatchQueue.main.async { self.done(true, false) }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        let cancelled = (error as NSError).code == NSUserCancelledError
        DispatchQueue.main.async { self.done(false, !cancelled) }
    }
}
