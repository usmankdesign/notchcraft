import AppKit
import Combine

/// Saves a Codable value as JSON in Application Support.
enum JSONStore {
    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let url = AppPaths.support.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let url = AppPaths.support.appendingPathComponent(name)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Notes and to-dos

struct Note: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var updatedAt = Date()

    var title: String {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return first.trimmingCharacters(in: .whitespaces).isEmpty ? "New note" : first
    }
}

struct TodoItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var isDone = false
    var createdAt = Date()
}

@MainActor
final class NotesStore: ObservableObject {
    @Published var notes: [Note] = [] { didSet { JSONStore.save(notes, to: "notes.json") } }
    @Published var todos: [TodoItem] = [] { didSet { JSONStore.save(todos, to: "todos.json") } }
    @Published var selectedNoteID: UUID?

    func load() {
        notes = JSONStore.load([Note].self, from: "notes.json") ?? []
        todos = JSONStore.load([TodoItem].self, from: "todos.json") ?? []
        selectedNoteID = notes.first?.id
    }

    var selectedNote: Note? {
        notes.first { $0.id == selectedNoteID } ?? notes.first
    }

    func newNote() {
        let note = Note(text: "")
        notes.insert(note, at: 0)
        selectedNoteID = note.id
    }

    func update(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = text
        notes[index].updatedAt = Date()
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if selectedNoteID == id { selectedNoteID = notes.first?.id }
    }

    func addTodo(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        todos.insert(TodoItem(title: trimmed), at: 0)
    }

    func toggle(_ item: TodoItem) {
        guard let index = todos.firstIndex(where: { $0.id == item.id }) else { return }
        todos[index].isDone.toggle()
    }

    func remove(_ item: TodoItem) {
        todos.removeAll { $0.id == item.id }
    }

    func clearDone() {
        todos.removeAll(where: \.isDone)
    }

    var openTodoCount: Int { todos.filter { !$0.isDone }.count }
}

// MARK: - Launcher: Shortcuts, apps and links

struct PinnedApp: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var path: String
}

struct WebLink: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var url: String
}

@MainActor
final class LaunchStore: ObservableObject {
    @Published var apps: [PinnedApp] = [] { didSet { JSONStore.save(apps, to: "apps.json") } }
    @Published var links: [WebLink] = [] { didSet { JSONStore.save(links, to: "links.json") } }
    @Published var pinnedShortcuts: [String] = [] { didSet { JSONStore.save(pinnedShortcuts, to: "shortcuts.json") } }
    @Published private(set) var availableShortcuts: [String] = []
    @Published private(set) var isLoadingShortcuts = false

    func load() {
        apps = JSONStore.load([PinnedApp].self, from: "apps.json") ?? Self.defaultApps()
        links = JSONStore.load([WebLink].self, from: "links.json") ?? []
        pinnedShortcuts = JSONStore.load([String].self, from: "shortcuts.json") ?? []
        refreshShortcuts()
    }

    private static func defaultApps() -> [PinnedApp] {
        ["com.apple.finder", "com.apple.Safari", "com.apple.Notes", "com.apple.systempreferences"].compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return PinnedApp(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), path: url.path)
        }
    }

    func refreshShortcuts() {
        isLoadingShortcuts = true
        Task { [weak self] in
            let names = await Self.listShortcuts()
            self?.availableShortcuts = names
            self?.isLoadingShortcuts = false
        }
    }

    private nonisolated static func listShortcuts() async -> [String] {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do { try process.run() } catch { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }.value
    }

    func run(shortcut name: String) {
        ShortcutsRunner.run(name)
    }

    func open(_ app: PinnedApp) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    func open(_ link: WebLink) {
        var string = link.url.trimmingCharacters(in: .whitespaces)
        if !string.contains("://") { string = "https://" + string }
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    func icon(for app: PinnedApp) -> NSImage {
        NSWorkspace.shared.icon(forFile: app.path)
    }

    func addApp(at url: URL) {
        guard !apps.contains(where: { $0.path == url.path }) else { return }
        apps.append(PinnedApp(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), path: url.path))
    }

    func togglePinned(shortcut name: String) {
        if pinnedShortcuts.contains(name) {
            pinnedShortcuts.removeAll { $0 == name }
        } else {
            pinnedShortcuts.append(name)
        }
    }
}
