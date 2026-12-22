import AppKit
import CoreGraphics

/// Tells whether the frontmost app is in full screen (a video, a presentation, a game),
/// from the window list. Only window sizes and owners are read, never titles or contents,
/// so it needs no Screen Recording permission.
@MainActor
enum FullScreen {
    private static var cached: (at: Date, value: Bool)?

    static func isFrontmostFullScreen() -> Bool {
        if let cached, Date().timeIntervalSince(cached.at) < 1 { return cached.value }
        let value = compute()
        cached = (Date(), value)
        return value
    }

    private static func compute() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              app.bundleIdentifier != "com.apple.finder",
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let pid = app.processIdentifier
        let screens = NSScreen.screens.map { $0.frame.size }
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            if screens.contains(where: { abs($0.width - bounds.width) < 1 && abs($0.height - bounds.height) < 1 }) {
                return true
            }
        }
        return false
    }
}

/// Installs the `notchcraft` command that ships inside the app into /usr/local/bin.
@MainActor
enum CommandLineTool {
    static let target = "/usr/local/bin/notchcraft"

    static var bundled: String? { Bundle.main.path(forResource: "notchcraft", ofType: nil) }

    static var isInstalled: Bool {
        guard let bundled else { return false }
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: target)) == bundled
    }

    static func install(completion: @escaping (Bool) -> Void) {
        guard let bundled else { completion(false); return }
        let manager = FileManager.default
        // Without admin rights first, when /usr/local/bin exists and is writable.
        if manager.isWritableFile(atPath: "/usr/local/bin") {
            try? manager.removeItem(atPath: target)
            let ok = (try? manager.createSymbolicLink(atPath: target, withDestinationPath: bundled)) != nil
            completion(ok)
            return
        }
        // Otherwise macOS asks for the password in its own dialog.
        let quoted = bundled.replacingOccurrences(of: "'", with: "'\\''")
        let command = "mkdir -p /usr/local/bin && ln -sf '\(quoted)' \(target)"
        let script = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let ran = (try? process.run()) != nil
            if ran { process.waitUntilExit() }
            let ok = ran && process.terminationStatus == 0
            await MainActor.run { completion(ok && isInstalled) }
        }
    }
}
