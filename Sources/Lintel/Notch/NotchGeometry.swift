import AppKit

/// Sizes of the notch on one display, in points. Screen rects use AppKit coordinates (origin bottom-left).
struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let hasHardwareNotch: Bool
    /// The size of the black area when closed with nothing to show: the camera housing, or a slim virtual notch.
    let closedSize: CGSize

    static let openContentWidth: CGFloat = 640
    static let openContentHeight: CGFloat = 214
    static let closedTopRadius: CGFloat = 6
    static let openTopRadius: CGFloat = 14
    static let closedBottomRadius: CGFloat = 10
    static let openBottomRadius: CGFloat = 26
    /// Extra width on each side of the camera when a live activity shows.
    static let activityWing: CGFloat = 40
    static let dropWing: CGFloat = 72

    init(screen: NSScreen) {
        screenFrame = screen.frame
        let topInset = screen.safeAreaInsets.top
        if topInset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            hasHardwareNotch = true
            let width = screen.frame.width - left.width - right.width
            closedSize = CGSize(width: max(120, width), height: topInset)
        } else {
            hasHardwareNotch = false
            // Match the menu bar so the virtual notch reads as part of the screen edge.
            let reserved = screen.frame.maxY - screen.visibleFrame.maxY
            let menuBarHeight = reserved > 0 ? reserved : (NSApp.mainMenu?.menuBarHeight ?? 24)
            closedSize = CGSize(width: 200, height: min(44, max(22, menuBarHeight)))
        }
    }

    var openSize: CGSize {
        CGSize(
            width: Self.openContentWidth + Self.openTopRadius * 2,
            height: max(Self.openContentHeight, closedSize.height + 176)
        )
    }

    /// The panel is sized for the open notch plus room for its shadow.
    var windowSize: CGSize {
        CGSize(width: openSize.width + 80, height: openSize.height + 50)
    }

    /// A rect of the given size, centred horizontally and touching the top edge of the screen.
    func rectOnScreen(size: CGSize) -> CGRect {
        CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}
