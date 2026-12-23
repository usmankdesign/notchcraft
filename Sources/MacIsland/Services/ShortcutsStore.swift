import AppKit

/// The Mac's Shortcuts, listed and run with Apple's `shortcuts` command-line tool.
@MainActor
final class ShortcutsStore: ObservableObject {
    @Published private(set) var all: [String] = []
    @Published private(set) var running: String?
    @Published var pinned: [String] {
        didSet { UserDefaults.standard.set(pinned, forKey: "shortcuts.pinned") }
    }

    var onNotice: ((String, String?, String) -> Void)?
    private var loadedAt = Date.distantPast

    init() {
        pinned = UserDefaults.standard.stringArray(forKey: "shortcuts.pinned") ?? []
    }

    /// Pinned shortcuts first, then the rest, for the Home widget.
    var featured: [String] {
        let rest = all.filter { !pinned.contains($0) }
        return pinned.filter { all.isEmpty || all.contains($0) } + rest
    }

    func reload(force: Bool = false) {
        guard force || Date().timeIntervalSince(loadedAt) > 60 else { return }
        loadedAt = Date()
        Task.detached {
            let output = Self.run(["list"]) ?? ""
            let names = output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            await MainActor.run { self.all = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
    }

    func run(_ name: String) {
        guard running == nil else { return }
        running = name
        Task.detached {
            let ok = Self.run(["run", name]) != nil
            await MainActor.run {
                self.running = nil
                self.onNotice?(name, ok ? "Shortcut finished" : "Shortcut failed", ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            }
        }
    }

    func togglePin(_ name: String) {
        if let index = pinned.firstIndex(of: name) { pinned.remove(at: index) } else { pinned.append(name) }
    }

    func openShortcutsApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    nonisolated private static func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
