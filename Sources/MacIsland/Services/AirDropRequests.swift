import AppKit
import ApplicationServices
import UniformTypeIdentifiers

/// AirDrop requests in the notch, with Decline and Accept, like the Dynamic Island.
///
/// macOS has no public way for an app to answer AirDrop, so MacIsland reads the system's own AirDrop
/// alert in Notification Center with the Accessibility permission it already uses for windows, shows
/// the sender and the file in the notch, and presses the alert's own button when you choose. macOS
/// still does the transfer. If the alert can't be read (a macOS update changed it, or Accessibility
/// is off), the system's alert works as usual.
@MainActor
final class AirDropRequests: ObservableObject {
    struct Request: Equatable, Identifiable {
        let id: String
        let sender: String
        let summary: String
        let contentType: UTType

        var fileIcon: NSImage { NSWorkspace.shared.icon(for: contentType) }
    }

    @Published private(set) var request: Request?

    private let settings: SettingsStore
    private var timer: Timer?
    private var alert: AXUIElement?
    /// Requests already answered here, so a closing alert doesn't show again.
    private var answered: Set<String> = []

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func accept() { answer(["Accept", "Save to Downloads", "Open"]) }
    func decline() { answer(["Decline"]) }

    private var previewUntil: Date?

    /// A made-up request, to check the card without anyone sending anything.
    func endPreview() {
        previewUntil = nil
        request = nil
    }

    func preview(seconds: Double = 8) {
        alert = nil
        previewUntil = Date().addingTimeInterval(seconds)
        request = Request(id: "preview", sender: "Aixa Rodriguez", summary: "Aixa Rodriguez would like to share a PDF.", contentType: .pdf)
    }

    static var airDropIcon: NSImage {
        let path = "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"
        if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.icon(forFile: path) }
        return NSImage(systemSymbolName: "dot.radiowaves.up.forward", accessibilityDescription: "AirDrop") ?? NSImage()
    }

    // MARK: Reading the alert

    private func poll() {
        if let previewUntil {
            guard Date() >= previewUntil else { return }
            self.previewUntil = nil
            request = nil
        }
        guard settings.airDropRequests, AXIsProcessTrusted(),
              let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else {
            if request != nil { request = nil }
            return
        }
        let app = AXUIElementCreateApplication(center.processIdentifier)
        guard let found = Self.findAirDropAlert(in: app) else {
            if request != nil { request = nil; alert = nil }
            return
        }
        guard !answered.contains(found.request.id) else { return }
        alert = found.element
        if request != found.request { request = found.request }
    }

    private static func findAirDropAlert(in app: AXUIElement) -> (element: AXUIElement, request: Request)? {
        for window in children(of: app, attribute: kAXWindowsAttribute) {
            // One cheap pass first, so the full walk only runs while an AirDrop alert is up.
            guard allText(in: window).contains(where: { $0.localizedCaseInsensitiveContains("AirDrop") }) else { continue }
            if let match = search(window, depth: 0) { return match }
        }
        return nil
    }

    /// Walks down to the notification whose text mentions AirDrop and which offers Accept or Decline.
    private static func search(_ element: AXUIElement, depth: Int) -> (element: AXUIElement, request: Request)? {
        guard depth < 12 else { return nil }
        // The deepest group that holds both the AirDrop text and its buttons is the alert itself,
        // not the list of every notification around it.
        for child in children(of: element, attribute: kAXChildrenAttribute) {
            if let match = search(child, depth: depth + 1) { return match }
        }
        guard string(element, kAXRoleAttribute) == kAXGroupRole as String else { return nil }
        let texts = allText(in: element)
        guard texts.joined(separator: " ").localizedCaseInsensitiveContains("AirDrop"),
              hasAction(element, matching: ["Accept", "Decline"]) else { return nil }
        return (element, makeRequest(from: texts))
    }

    private static func makeRequest(from texts: [String]) -> Request {
        let body = texts.first { $0.localizedCaseInsensitiveContains("share") || $0.localizedCaseInsensitiveContains("send") }
            ?? texts.first { !$0.localizedCaseInsensitiveContains("airdrop") && $0.count > 3 }
            ?? ""
        var sender = body
        for marker in [" would like to share", " wants to share", " would like to send", " is sharing", " wants to send"] {
            if let range = body.range(of: marker, options: .caseInsensitive) {
                sender = String(body[..<range.lowerBound])
                break
            }
        }
        sender = sender.trimmingCharacters(in: CharacterSet(charactersIn: "“”\"' ").union(.whitespaces))
        if sender.isEmpty || sender == body { sender = texts.first { !$0.localizedCaseInsensitiveContains("airdrop") } ?? "Someone nearby" }

        let lower = body.lowercased()
        let type: UTType
        if lower.contains("pdf") { type = .pdf }
        else if lower.contains("photo") || lower.contains("image") || lower.contains("picture") { type = .jpeg }
        else if lower.contains("video") || lower.contains("movie") { type = .movie }
        else if lower.contains("link") || lower.contains("website") || lower.contains("url") { type = .url }
        else if lower.contains("contact") { type = .vCard }
        else if lower.contains("audio") || lower.contains("song") { type = .audio }
        else if lower.contains("folder") { type = .folder }
        else { type = .data }
        return Request(id: texts.joined(separator: "|"), sender: sender, summary: body, contentType: type)
    }

    // MARK: Answering

    private func answer(_ names: [String]) {
        guard let request else { return }
        self.request = nil
        previewUntil = nil
        guard let alert else { return }
        answered.insert(request.id)
        if Self.press(in: alert, matching: names) { return }
        // The buttons can be hidden until the alert is hovered; its own named actions still work.
        _ = Self.performNamedAction(on: alert, matching: names)
    }

    private static func press(in element: AXUIElement, matching names: [String], depth: Int = 0) -> Bool {
        guard depth < 10 else { return false }
        let role = string(element, kAXRoleAttribute)
        if role == kAXButtonRole as String || role == kAXMenuButtonRole as String {
            let label = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)].compactMap { $0 }.joined(separator: " ")
            if names.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
                AXUIElementPerformAction(element, kAXPressAction as CFString)
                if role == kAXMenuButtonRole as String { pickFromMenu(of: element, names: names) }
                return true
            }
        }
        for child in children(of: element, attribute: kAXChildrenAttribute) {
            if press(in: child, matching: names, depth: depth + 1) { return true }
        }
        return false
    }

    /// Accept can be a menu (Open with…, Save to Downloads); choose the first matching item.
    private static func pickFromMenu(of button: AXUIElement, names: [String]) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            let items = children(of: button, attribute: kAXChildrenAttribute)
                .flatMap { children(of: $0, attribute: kAXChildrenAttribute) }
                .filter { string($0, kAXRoleAttribute) == kAXMenuItemRole as String }
            let item = items.first { item in
                let title = string(item, kAXTitleAttribute) ?? ""
                return names.contains { title.localizedCaseInsensitiveContains($0) }
            } ?? items.first
            if let item { AXUIElementPerformAction(item, kAXPressAction as CFString) }
        }
    }

    private static func performNamedAction(on element: AXUIElement, matching names: [String], depth: Int = 0) -> Bool {
        guard depth < 6 else { return false }
        for action in actionNames(of: element) where names.contains(where: { action.localizedCaseInsensitiveContains($0) }) {
            if AXUIElementPerformAction(element, action as CFString) == .success { return true }
        }
        for child in children(of: element, attribute: kAXChildrenAttribute) {
            if performNamedAction(on: child, matching: names, depth: depth + 1) { return true }
        }
        return false
    }

    private static func hasAction(_ element: AXUIElement, matching names: [String], depth: Int = 0) -> Bool {
        guard depth < 8 else { return false }
        if actionNames(of: element).contains(where: { action in names.contains { action.localizedCaseInsensitiveContains($0) } }) { return true }
        let role = string(element, kAXRoleAttribute)
        if role == kAXButtonRole as String || role == kAXMenuButtonRole as String {
            let label = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)].compactMap { $0 }.joined(separator: " ")
            if names.contains(where: { label.localizedCaseInsensitiveContains($0) }) { return true }
        }
        return children(of: element, attribute: kAXChildrenAttribute).contains { hasAction($0, matching: names, depth: depth + 1) }
    }

    // MARK: AX helpers

    private static func children(of element: AXUIElement, attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else { return [] }
        return array
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        let text = value as? String
        return text?.isEmpty == false ? text : nil
    }

    private static func actionNames(of element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let list = names as? [String] else { return [] }
        return list
    }

    private static func allText(in element: AXUIElement, depth: Int = 0) -> [String] {
        guard depth < 8 else { return [] }
        var texts: [String] = []
        let role = string(element, kAXRoleAttribute)
        if role == kAXStaticTextRole as String, let value = string(element, kAXValueAttribute) { texts.append(value) }
        if let description = string(element, kAXDescriptionAttribute), role != kAXButtonRole as String { texts.append(description) }
        if let title = string(element, kAXTitleAttribute), role != kAXButtonRole as String { texts.append(title) }
        for child in children(of: element, attribute: kAXChildrenAttribute) {
            texts += allText(in: child, depth: depth + 1)
        }
        var seen = Set<String>()
        return texts.filter { seen.insert($0).inserted }
    }
}
