import AppKit
import SwiftUI

/// While the notch is open, the menu bar's apps and icons fold away into it, the way the iPhone
/// status bar makes room for the Dynamic Island. A black strip grows out from the notch across
/// the menu bar, and shrinks back into the notch when it closes. It never takes clicks.
final class MenuBarCoverPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // One step under the notch, so the notch's rounded corners sit on top of the strip.
        level = NSWindow.Level(rawValue: NotchPanel.notchLevel.rawValue - 1)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The menu bar's strip at the top of a screen.
    static func frame(for screen: NSScreen, fallbackHeight: CGFloat) -> CGRect {
        var height = screen.frame.maxY - screen.visibleFrame.maxY
        if height <= 0 || height > 60 { height = max(NSStatusBar.system.thickness, fallbackHeight) }
        height = max(height, screen.safeAreaInsets.top)
        return CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
    }
}

struct MenuBarCoverView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var settings: SettingsStore

    var body: some View {
        GeometryReader { proxy in
            let open = vm.isOpen && settings.hideMenuBarWhileOpen
            let width = open ? proxy.size.width : vm.baseSize.width
            Rectangle()
                .fill(Color.black)
                .frame(width: width, height: proxy.size.height)
                // Soft ends while it travels, so the icons look like they slide under it.
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: open ? 0.0 : 0.25),
                            .init(color: .black, location: open ? 1.0 : 0.75),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .opacity(open ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(vm.animation, value: open)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
