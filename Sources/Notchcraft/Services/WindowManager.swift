import AppKit
import ApplicationServices

/// Moves and resizes the frontmost window: halves, thirds, maximise, centre, next display.
/// Uses the Accessibility API, so it needs Accessibility permission, like every window manager.
@MainActor
enum WindowManager {
    enum Action: String, CaseIterable, Identifiable {
        case leftHalf, rightHalf, topHalf, bottomHalf, maximize, center, leftThird, middleThird, rightThird, nextDisplay

        var id: String { rawValue }

        var title: String {
            switch self {
            case .leftHalf: "Left Half"
            case .rightHalf: "Right Half"
            case .topHalf: "Top Half"
            case .bottomHalf: "Bottom Half"
            case .maximize: "Maximize"
            case .center: "Center"
            case .leftThird: "Left Third"
            case .middleThird: "Middle Third"
            case .rightThird: "Right Third"
            case .nextDisplay: "Next Display"
            }
        }

        var symbol: String {
            switch self {
            case .leftHalf: "rectangle.lefthalf.filled"
            case .rightHalf: "rectangle.righthalf.filled"
            case .topHalf: "rectangle.tophalf.filled"
            case .bottomHalf: "rectangle.bottomhalf.filled"
            case .maximize: "rectangle.fill"
            case .center: "rectangle.center.inset.filled"
            case .leftThird: "rectangle.leadingthird.inset.filled"
            case .middleThird: "rectangle.center.inset.filled"
            case .rightThird: "rectangle.trailingthird.inset.filled"
            case .nextDisplay: "rectangle.on.rectangle"
            }
        }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func askForPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// The app that was in front before Notchcraft, so actions from the notch move the right window.
    static var lastApp: NSRunningApplication?

    static func trackFrontmostApp() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { lastApp = app }
        }
        lastApp = NSWorkspace.shared.frontmostApplication
    }

    @discardableResult
    static func perform(_ action: Action) -> Bool {
        guard isTrusted else { askForPermission(); return false }
        let front = NSWorkspace.shared.frontmostApplication
        let app = (front?.bundleIdentifier == Bundle.main.bundleIdentifier ? lastApp : front) ?? lastApp
        guard let app else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success
                || AXUIElementCopyAttributeValue(element, kAXMainWindowAttribute as CFString, &value) == .success,
              let window = value, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return false }
        let axWindow = window as! AXUIElement
        guard let current = frame(of: axWindow) else { return false }

        let screens = NSScreen.screens
        let screen = screens.first { $0.frame.contains(CGPoint(x: current.midX, y: flip(current.midY))) } ?? NSScreen.main ?? screens[0]
        var target: NSScreen = screen
        if action == .nextDisplay, screens.count > 1, let index = screens.firstIndex(of: screen) {
            target = screens[(index + 1) % screens.count]
        }
        let area = target.visibleFrame
        var rect: CGRect
        switch action {
        case .leftHalf: rect = CGRect(x: area.minX, y: area.minY, width: area.width / 2, height: area.height)
        case .rightHalf: rect = CGRect(x: area.midX, y: area.minY, width: area.width / 2, height: area.height)
        case .topHalf: rect = CGRect(x: area.minX, y: area.midY, width: area.width, height: area.height / 2)
        case .bottomHalf: rect = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height / 2)
        case .maximize: rect = area
        case .center:
            let size = CGSize(width: min(current.width, area.width), height: min(current.height, area.height))
            rect = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        case .leftThird: rect = CGRect(x: area.minX, y: area.minY, width: area.width / 3, height: area.height)
        case .middleThird: rect = CGRect(x: area.minX + area.width / 3, y: area.minY, width: area.width / 3, height: area.height)
        case .rightThird: rect = CGRect(x: area.minX + area.width * 2 / 3, y: area.minY, width: area.width / 3, height: area.height)
        case .nextDisplay:
            let old = screen.visibleFrame
            let rx = (CGFloat(current.minX) - old.minX) / old.width
            let ry = (flip(current.maxY) - old.minY) / old.height
            let size = CGSize(width: min(current.width, area.width), height: min(current.height, area.height))
            rect = CGRect(x: area.minX + rx * area.width, y: area.minY + ry * area.height, width: size.width, height: size.height)
        }
        setFrame(axWindow, cocoa: rect.integral)
        return true
    }

    /// The window's frame in Accessibility's top-left coordinates.
    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue
        else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }

    private static func setFrame(_ window: AXUIElement, cocoa rect: CGRect) {
        var origin = CGPoint(x: rect.minX, y: flip(rect.maxY))
        var size = rect.size
        // Size, then position, then size again: some apps clamp the size against the old position.
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
        if let value = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
    }

    /// Converts between Cocoa's bottom-left and Accessibility's top-left y, using the main display.
    private static func flip(_ y: CGFloat) -> CGFloat {
        (NSScreen.screens.first?.frame.height ?? 0) - y
    }
}
