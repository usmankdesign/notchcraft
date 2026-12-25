import AppKit
import SwiftUI

/// A borderless panel that floats above the menu bar on every Space, including full-screen apps.
final class NotchPanel: NSPanel {
    init(frame: CGRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Setting isFloatingPanel resets the level to .floating (below the menu bar), so it has to come
        // before the level is set.
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        level = Self.notchLevel
    }

    /// Above the menu bar and its status items, but below menus, so a right-click menu
    /// inside the notch still appears on top.
    static let notchLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)

    /// Puts the level back if anything (AppKit or a Space change) lowered it.
    func keepAboveMenuBar() {
        if level != Self.notchLevel { level = Self.notchLevel }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The notch never activates the app, so every click would be a "first click" that scroll views,
    /// lists and text fields ignore. Becoming key on mouse-down (without activating the app) lets
    /// every control respond to the first click.
    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown) && !isKeyWindow {
            makeKey()
            keepAboveMenuBar()
        }
        super.sendEvent(event)
    }

    /// Hands the keyboard back to the app the user was in.
    func giveUpKey() {
        guard isKeyWindow else { return }
        orderOut(nil)
        keepAboveMenuBar()
        orderFrontRegardless()
    }

    /// AppKit normally pushes windows below the menu bar. The notch has to sit flush with the top edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// Pins the panel to the top centre of a screen, ignoring the menu bar.
    func pin(to frame: NSRect) {
        keepAboveMenuBar()
        setFrame(frame, display: true)
        setFrameOrigin(frame.origin)
    }
}

/// Lets the first click on a button work even though MacIsland never becomes the active app.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Runs the notch on one display: positions the panel, opens and closes it on hover,
/// and lets clicks through to the menu bar whenever the pointer is elsewhere.
@MainActor
final class NotchController {
    let screen: NSScreen
    let vm: NotchViewModel

    private let services: Services
    private let panel: NotchPanel
    private lazy var menuBarCover = MenuBarCover(screen: screen) { [weak self] in self?.close() }
    private var openTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var scrollMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var swipeAccumulator: CGFloat = 0
    private var swipeConsumed = false

    init(screen: NSScreen, services: Services) {
        self.screen = screen
        self.services = services
        let geometry = NotchGeometry(screen: screen)
        vm = NotchViewModel(geometry: geometry, services: services)
        panel = NotchPanel(frame: geometry.rectOnScreen(size: geometry.windowSize))

        let host = FirstClickHostingView(rootView: NotchContainerView(services: services, vm: vm))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: geometry.windowSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.pin(to: geometry.rectOnScreen(size: geometry.windowSize))

        panel.orderFrontRegardless()

        vm.openHandler = { [weak self] tab in self?.open(tab: tab) }
        vm.closeHandler = { [weak self] in self?.close() }
        vm.searchHandler = { [weak self] in self?.openSearch() }

        // Clicking away from search closes it, as Spotlight does.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.vm.isOpen, self.vm.tab == .search else { return }
                self.close()
            }
        }

        // Two-finger swipes left and right on the open notch move between panels.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let phase = event.phase
            let precise = event.hasPreciseScrollingDeltas
            let consumed = MainActor.assumeIsolated {
                self?.handleSwipe(dx: dx, dy: dy, phase: phase, precise: precise) ?? false
            }
            return consumed ? nil : event
        }
    }

    private func handleSwipe(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase, precise: Bool) -> Bool {
        guard vm.isOpen, precise, services.settings.swipeBetweenTabs,
              vm.tab != .shelf, vm.tab != .clipboard, vm.tab != .notes, vm.tab != .search,
              hitRect().contains(NSEvent.mouseLocation)
        else { return false }
        if phase.contains(.began) {
            swipeAccumulator = 0
            swipeConsumed = false
        }
        guard abs(dx) > abs(dy) * 1.4 || abs(swipeAccumulator) > 0 else { return false }
        swipeAccumulator += dx
        if !swipeConsumed && abs(swipeAccumulator) > 60 {
            swipeConsumed = true
            vm.selectTab(offset: swipeAccumulator < 0 ? 1 : -1)
            if services.settings.hapticsEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            swipeAccumulator = 0
            swipeConsumed = false
        }
        return true
    }

    func tearDown() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        openTask?.cancel()
        closeTask?.cancel()
        panel.orderOut(nil)
        panel.close()
        menuBarCover.tearDown()

    }

    // MARK: Pointer

    func handleMouse(at point: NSPoint, fileDragging: Bool) {
        let dragging = fileDragging && screen.frame.contains(point)
        if vm.isFileDragging != dragging {
            withAnimation(vm.animation) { vm.isFileDragging = dragging }
        }

        let inside = hitRect().contains(point)
        panel.ignoresMouseEvents = !(vm.isOpen || inside)
        let hovering = inside && !vm.isOpen
        if vm.isHovering != hovering {
            withAnimation(.spring(duration: 0.3, bounce: 0.4, blendDuration: 0.2)) { vm.isHovering = hovering }
        }
        // The music wave on the right is a control of its own: hovering it shows play/pause
        // and keeps the notch closed, like the reference apps.
        let onWave = hovering && !dragging && isOverMediaWave(point)
        if vm.isHoveringMediaControl != onWave {
            withAnimation(.spring(duration: 0.3, bounce: 0.38, blendDuration: 0.2)) { vm.isHoveringMediaControl = onWave }
        }
        if onWave {
            openTask?.cancel()
            openTask = nil
            return
        }
        // An AirDrop request has its own buttons; hovering it mustn't open the notch over them.
        // Alerts with their own buttons or tap action mustn't open the notch on hover.
        let hasOwnAction: Bool = {
            switch vm.liveActivity {
            case .airdrop, .copilotAnswer: return true
            default: return false
            }
        }()
        if !vm.isOpen, hasOwnAction {
            openTask?.cancel()
            openTask = nil
            return
        }

        if inside {
            cancelClose()
            guard !vm.isOpen, openTask == nil, services.settings.openOnHover || dragging else { return }
            let delay = dragging ? 0.05 : services.settings.hoverDelay
            openTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                self.openTask = nil
                if self.hitRect().contains(NSEvent.mouseLocation) {
                    self.open(tab: dragging ? .shelf : nil)
                }
            }
        } else {
            openTask?.cancel()
            openTask = nil
            guard vm.isOpen, !vm.isPinned, closeTask == nil else { return }
            closeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(max(0.05, self?.services.settings.closeDelay ?? 0.3)))
                guard let self, !Task.isCancelled else { return }
                self.closeTask = nil
                if !self.vm.isPinned && !self.hitRect().contains(NSEvent.mouseLocation) && !self.isTyping {
                    self.close()
                }
            }
        }
    }

    private func isOverMediaWave(_ point: NSPoint) -> Bool {
        guard case .media = vm.liveActivity else { return false }
        let rect = vm.geometry.rectOnScreen(size: vm.closedSize)
        let cameraEdge = rect.midX + vm.baseSize.width / 2
        return point.x > cameraEdge && point.x <= rect.maxX + 8 && point.y >= rect.minY - 4
    }

    /// While a text field in the notch is being edited, leaving with the pointer doesn't close it.
    private var isTyping: Bool {
        guard services.settings.keepOpenWhileTyping, panel.isKeyWindow else { return false }
        return panel.firstResponder is NSTextView
    }

    /// Where the pointer counts as "on the notch", in screen coordinates.
    private func hitRect() -> CGRect {
        let geometry = vm.geometry
        if vm.isOpen {
            // The notch plus the tab dock under it, so moving down to the dock doesn't close the notch.
            let open = vm.openSize
            let dock = NotchGeometry.dockWidth(tabs: services.settings.tabs.count)
            let size = CGSize(width: max(open.width, dock), height: open.height + NotchGeometry.dockGap + NotchGeometry.dockHeight)
            return geometry.rectOnScreen(size: size).insetBy(dx: -12, dy: -12)
        }
        var size = vm.closedSize
        if vm.secondaryActivity != nil {
            size.width += (vm.bubbleDiameter + NotchViewModel.bubbleGap) * 2
        }
        if vm.isFileDragging {
            size.width += 160
            size.height += 60
        }
        size.width = max(size.width, 200) + 16
        size.height = max(size.height, 8) + 4
        return geometry.rectOnScreen(size: size)
    }

    private func cancelClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    // MARK: Open and close

    func open(tab: NotchTab? = nil, pin: Bool = false) {
        panel.keepAboveMenuBar()
        if let tab {
            // A panel that became a section opens its parent on that section.
            if let merged = tab.mergedInto {
                if !merged.section.isEmpty { UserDefaults.standard.set(merged.section, forKey: "section." + merged.tab.rawValue) }
                vm.tab = merged.tab
            } else {
                vm.tab = tab
            }
        } else if !vm.isOpen {
            if let contextual = services.contextTab() {
                vm.tab = contextual
            } else if !services.settings.tabs.contains(vm.tab) {
                vm.tab = services.settings.tabs.first ?? .media
            }
        }
        if pin { vm.isPinned = true }
        cancelClose()
        guard !vm.isOpen else { return }
        panel.ignoresMouseEvents = false
        withAnimation(vm.animation) {
            vm.isHovering = false
            vm.isOpen = true
        }
        if services.settings.hideMenuBarWhileOpen { menuBarCover.show() }
        if services.settings.hapticsEnabled {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    /// Saves a picture of the notch as it really draws, closed and on every panel, so the design can be
    /// checked without looking at the screen. Triggered by macisland://snapshot.
    func snapshot(to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func save(_ name: String) {
            guard let view = panel.contentView else { return }
            let bounds = view.bounds
            guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            view.cacheDisplay(in: bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
        let wasPinned = vm.isPinned
        close()
        try? await Task.sleep(for: .milliseconds(700))
        save("00-closed")
        for (index, tab) in services.settings.tabs.enumerated() {
            open(tab: tab, pin: true)
            try? await Task.sleep(for: .milliseconds(900))
            save(String(format: "%02d-%@", index + 1, tab.rawValue))
        }
        services.search.reset()
        open(tab: .search, pin: true)
        services.search.query = "notch"
        try? await Task.sleep(for: .milliseconds(1800))
        save("90-search")
        services.search.reset()
        close()
        services.airDrop.preview(seconds: 4)
        try? await Task.sleep(for: .milliseconds(1200))
        save("91-airdrop")
        services.airDrop.endPreview()
        services.connections.show(name: "Preview AirPods Pro \(Int(Date().timeIntervalSince1970))", symbol: "airpodspro", battery: 82)
        try? await Task.sleep(for: .milliseconds(1400))
        save("92-device")
        services.connections.dismiss()
        services.power.charging(level: 20)
        try? await Task.sleep(for: .milliseconds(900))
        save("93-charging")
        services.power.low(level: 20)
        try? await Task.sleep(for: .milliseconds(900))
        save("94-low-battery")
        services.power.dismiss()
        try? await Task.sleep(for: .milliseconds(500))
        services.mirror.showSample()
        try? await Task.sleep(for: .milliseconds(1100))
        save("95-notification")
        services.notices.dismiss()
        vm.isPinned = wasPinned
        close()
    }

    func close() {
        cancelClose()
        openTask?.cancel()
        openTask = nil
        vm.pinnedByAgent = false
        withAnimation(vm.animation) {
            vm.isOpen = false
            vm.isPinned = false
        }
        menuBarCover.hide()
        panel.ignoresMouseEvents = !hitRect().contains(NSEvent.mouseLocation)
        panel.giveUpKey()
    }

    /// Opens Spotlight in the notch, or closes it when it's already showing.
    func openSearch() {
        if vm.isOpen && vm.tab == .search {
            close()
            return
        }
        services.search.reset()
        withAnimation(NotchViewModel.tabSpring) { open(tab: .search, pin: true) }
        panel.makeKey()
    }

    func toggleFromKeyboard() {
        if vm.isOpen {
            close()
        } else {
            open(pin: true)
            panel.makeKey()
        }
    }

    /// Opens a panel without the pointer, then tucks back in unless the user moves onto it.
    func present(tab: NotchTab, autoCloseAfter seconds: Double? = nil) {
        open(tab: tab)
        guard let seconds else { return }
        closeTask?.cancel()
        closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.closeTask = nil
            if !self.vm.isPinned && !self.hitRect().contains(NSEvent.mouseLocation) {
                self.close()
            }
        }
    }

    func presentAgentRequest() {
        NSSound(named: "Tink")?.play()
        guard services.settings.openOnAgentRequest else { return }
        let wasPinned = vm.isPinned
        open(tab: .agent, pin: true)
        if !wasPinned { vm.pinnedByAgent = true }
        panel.makeKey()
    }

    func releaseAgentPin() {
        guard vm.pinnedByAgent else { return }
        vm.pinnedByAgent = false
        vm.isPinned = false
        if !hitRect().contains(NSEvent.mouseLocation) {
            close()
        }
    }
}

/// Tracks the pointer across all apps and notices when a file drag is under way.
/// Mouse-move monitoring needs no special permission.
@MainActor
final class MouseTracker {
    var onUpdate: ((NSPoint, Bool) -> Void)?

    private var monitors: [Any] = []
    private var dragPasteboardCount = NSPasteboard(name: .drag).changeCount
    private var isFileDragging = false

    func start() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            dragPasteboardCount = NSPasteboard(name: .drag).changeCount
        case .leftMouseUp, .mouseMoved:
            isFileDragging = false
        case .leftMouseDragged:
            if !isFileDragging {
                let pasteboard = NSPasteboard(name: .drag)
                if pasteboard.changeCount != dragPasteboardCount,
                   pasteboard.types?.contains(.fileURL) == true {
                    isFileDragging = true
                }
            }
        default:
            break
        }
        if NSEvent.pressedMouseButtons == 0 { isFileDragging = false }
        onUpdate?(NSEvent.mouseLocation, isFileDragging)
    }
}


/// Hides the menu bar while the notch is open, the way MacNotch does: a strip of your own wallpaper,
/// cropped and scaled exactly as macOS draws it, fades in over the menu bar, so its items dissolve and
/// only the desktop shows. No black bar, nothing changed in macOS, and no Screen Recording permission.
/// Windows never reach under the menu bar, so the wallpaper is always what's behind it.
/// A click on the strip closes the notch.
@MainActor
final class MenuBarCover {
    private let screen: NSScreen
    private let onClick: () -> Void
    private var window: NSPanel?
    private var imageView: NSImageView?
    private var cacheKey: String?
    private var cachedStrip: NSImage?

    init(screen: NSScreen, onClick: @escaping () -> Void) {
        self.screen = screen
        self.onClick = onClick
    }

    /// The menu bar's height on this display, or zero when it's hidden (full screen, or set to hide).
    private var height: CGFloat {
        let reserved = screen.frame.maxY - screen.visibleFrame.maxY
        return max(reserved, screen.safeAreaInsets.top)
    }

    func show() {
        let height = self.height
        guard height > 0, screen.visibleFrame.maxY < screen.frame.maxY,
              let strip = wallpaperStrip(height: height) else { return }
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
        let window = self.window ?? makeWindow()
        imageView?.image = strip
        window.setFrame(frame, display: true)
        if !window.isVisible { window.alphaValue = 0 }
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }
    }

    func hide() {
        guard let window, window.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                if window.alphaValue < 0.05 { window.orderOut(nil) }
            }
        })
    }

    func tearDown() {
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    // MARK: The wallpaper behind the menu bar

    /// The top of the desktop picture, placed the way System Settings › Wallpaper places it
    /// (fill, fit, stretch or centre). Cached until the picture, its options or the display change.
    private func wallpaperStrip(height: CGFloat) -> NSImage? {
        let workspace = NSWorkspace.shared
        guard let url = workspace.desktopImageURL(for: screen) else { return nil }
        let options = workspace.desktopImageOptions(for: screen) ?? [:]
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = screen.frame.size
        let key = "\(url.path)|\(modified)|\(options.description)|\(size.width)x\(size.height)|\(height)"
        if key == cacheKey, let cachedStrip { return cachedStrip }

        guard let picture = NSImage(contentsOf: url),
              let cgImage = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Pixels to points as macOS does: an image is laid out at the display's scale.
        let scale = screen.backingScaleFactor
        let natural = CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        let scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) } ?? .scaleProportionallyUpOrDown
        let clipping = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fill = (options[.fillColor] as? NSColor) ?? .black

        let drawn: CGSize
        switch scaling {
        case .scaleAxesIndependently:
            drawn = size
        case .scaleNone:
            drawn = natural
        case .scaleProportionallyDown:
            let factor = min(1, min(size.width / natural.width, size.height / natural.height))
            drawn = CGSize(width: natural.width * factor, height: natural.height * factor)
        default:
            let wide = size.width / natural.width, tall = size.height / natural.height
            let factor = clipping ? max(wide, tall) : min(wide, tall)
            drawn = CGSize(width: natural.width * factor, height: natural.height * factor)
        }
        // Centred on the display, in top-left coordinates.
        let placed = CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height)

        let strip = NSImage(size: CGSize(width: size.width, height: height), flipped: true) { bounds in
            fill.setFill()
            bounds.fill()
            NSGraphicsContext.current?.imageInterpolation = .high
            picture.draw(in: placed, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        cacheKey = key
        cachedStrip = strip
        return strip
    }

    private func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NotchPanel.notchLevel.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = ClickView()
        view.onClick = onClick
        let image = NSImageView()
        image.imageScaling = .scaleAxesIndependently
        image.autoresizingMask = [.width, .height]
        view.addSubview(image)
        panel.contentView = view
        image.frame = view.bounds
        imageView = image
        window = panel
        return panel
    }

    private final class ClickView: NSView {
        var onClick: (() -> Void)?
        override func mouseDown(with event: NSEvent) { onClick?() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    }
}
