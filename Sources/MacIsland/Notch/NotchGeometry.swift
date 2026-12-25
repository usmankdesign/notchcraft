import AppKit

/// Sizes of the notch on one display, in points. Screen rects use AppKit coordinates (origin bottom-left).
struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let hasHardwareNotch: Bool
    /// The size of the black area when closed with nothing to show: the camera housing, or a slim virtual notch.
    let closedSize: CGSize

    static let openContentWidth: CGFloat = 640
    static let openContentHeight: CGFloat = 248
    /// One radius for every outer corner where the notch meets the menu bar, open or closed:
    /// the same as the display's own rounded corners.
    /// Set in Settings › Appearance › Corner roundness, so it can be matched to the display by eye.
    static var screenCornerRadius: CGFloat {
        let value = UserDefaults.standard.double(forKey: "cornerRadius")
        return value > 0 ? CGFloat(value) : 20
    }
    /// The closed notch's flare where it meets the top of the screen.
    static let closedTopRadius: CGFloat = 11
    /// The same radius as the MacBook display's own rounded top corners, so the open notch's
    /// outer curves read as part of the screen's edge.
    static var openTopRadius: CGFloat { screenCornerRadius }
    /// Space between the open notch's sides and its content: the flare plus a margin that matches the
    /// bottom corners, so nothing runs into the curve however small the flare is set.
    static var openSideInset: CGFloat { openTopRadius + 20 }
    static let closedBottomRadius: CGFloat = 10
    static let openBottomRadius: CGFloat = 46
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

    /// The open notch takes about two thirds of the screen's width, so a MacBook fits five widgets
    /// and a row of panels, and an external display gets room to match.
    var openContentWidth: CGFloat {
        min(1180, max(Self.openContentWidth, (screenFrame.width * 0.64).rounded()))
    }

    func openSize(scale: CGFloat, tab: NotchTab? = nil) -> CGSize {
        // Each panel gets the width its content needs, so Now Playing is compact and Home is wide.
        let full = openContentWidth * scale
        let content = tab.map { min(full, $0.preferredWidth * scale) } ?? full
        return CGSize(
            width: (min(content, screenFrame.width - 40)).rounded() + Self.openSideInset * 2,
            height: max(((tab?.preferredHeight ?? Self.openContentHeight) * scale).rounded(), closedSize.height + 176)
        )
    }

    /// The panel is sized for the largest open notch plus room for its shadow.
    var windowSize: CGSize {
        let largest = openSize(scale: NotchSize.large.scale)
        let tallest = openSize(scale: NotchSize.large.scale, tab: .search)
        return CGSize(width: largest.width + 80, height: max(largest.height, tallest.height) + Self.dockGap + Self.dockHeight + 50)
    }

    // The tab dock: a pill of every panel, floating just under the open notch.
    static let dockGap: CGFloat = 10
    static let dockHeight: CGFloat = 30
    static let dockPadding: CGFloat = 4
    static let dockSpacing: CGFloat = 2

    static func dockWidth(tabs: Int) -> CGFloat {
        CGFloat(tabs) * 26 + CGFloat(max(tabs - 1, 0)) * dockSpacing + dockPadding * 2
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
