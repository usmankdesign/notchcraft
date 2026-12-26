import AppKit
import SwiftUI

/// macOS system colors, so the notch follows the accent color chosen in System Settings › Appearance.
enum Theme {
    static var accent: Color { Color(nsColor: .controlAccentColor) }
    static let mint = Color(nsColor: .systemGreen)
    static let red = Color(nsColor: .systemRed)
    /// The iPhone's Silent-mode orange-red.
    static let silent = Color(red: 1.0, green: 0.30, blue: 0.20)
    static let blue = Color(nsColor: .systemBlue)
    static let yellow = Color(nsColor: .systemYellow)
    static let orange = Color(nsColor: .systemOrange)
    static let surface = Color.white.opacity(0.08)
    static let surfaceStrong = Color.white.opacity(0.16)
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.45)
    static let card = Color.white.opacity(0.07)
    static let separator = Color.white.opacity(0.09)

    static func tint(_ tint: NoticeCenter.NoticeTint) -> Color {
        switch tint {
        case .accent: accent
        case .mint: mint
        case .blue: blue
        case .red: red
        case .yellow: yellow
        case .orange: orange
        case .white: .white
        }
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later when built with that SDK; a frosted material otherwise.
    @ViewBuilder
    func notchGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(VisualEffectBackground().clipShape(shape))
        }
        #else
        self.background(VisualEffectBackground().clipShape(shape))
        #endif
    }
}

/// Corner radii for every rounded shape in MacIsland, always drawn with Apple's continuous curve.
/// They nest like Apple's: a shape inside another keeps the outer radius minus the space between them,
/// so the open notch's 40 pt corners hold 20 pt cards at 20 pt in, which hold 12 pt rows, and so on.
enum Radius {
    /// Badges, tags, small artwork.
    static let xs: CGFloat = 6
    /// Icon tiles, chips, small controls.
    static let sm: CGFloat = 10
    /// Rows inside a card.
    static let row: CGFloat = 12
    /// Buttons and mid-size tiles.
    static let md: CGFloat = 14
    /// Large tiles.
    static let tile: CGFloat = 16
    /// Cards and widgets, concentric with the open notch.
    static let card: CGFloat = 20
    /// Sheets and the biggest cards, like the Lock Screen's Now Playing.
    static let sheet: CGFloat = 28
}

/// Scales down slightly while pressed, like a control on iOS.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}

/// A rounded card, like an iOS widget.
struct Card<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: () -> Content
    /// On Home, widgets sit straight on the notch's black, separated by hairlines, like system UI.
    @Environment(\.cardsAreBare) private var bare

    var body: some View {
        content()
            .padding(bare ? 4 : padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(bare ? Color.clear : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(Color.white.opacity(bare ? 0 : 0.06), lineWidth: 0.5))
    }
}

private struct CardsAreBareKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var cardsAreBare: Bool {
        get { self[CardsAreBareKey.self] }
        set { self[CardsAreBareKey.self] = newValue }
    }
}

/// The hairline between Home widgets.
struct WidgetDivider: View {
    var body: some View {
        Rectangle()
            .fill(LinearGradient(colors: [.clear, Color.white.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom))
            .frame(width: 1)
            .padding(.vertical, 6)
    }
}

/// A thin level meter, used for volume and brightness.
struct LevelBar: View {
    let level: Double
    var tint: Color = .white

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(tint).frame(width: max(3, proxy.size.width * level))
            }
        }
        .animation(.spring(duration: 0.25, bounce: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// The native macOS segmented control.
struct SegmentedPicker<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.0) { option in
                Text(option.1).tag(option.0)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }
}

/// The notch outline: flared top corners that meet the screen edge, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(topRadius, rect.width / 4)
        let body = CGRect(x: rect.minX + top, y: rect.minY, width: max(0, rect.width - top * 2), height: rect.height)
        let bottom = min(bottomRadius, body.height / 2, body.width / 2)
        // The bottom corners are Apple's own continuous curve (the squircle of app icons and iPhone
        // corners), drawn by SwiftUI itself rather than approximated.
        var path = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: 0,
            style: .continuous
        ).path(in: body)
        guard top > 0 else { return path }
        // The shoulders flow out into the top edge with a true arc, like the display's own corners.
        // Each reaches half a point into the body, so no seam shows where they meet.
        let overlap: CGFloat = 0.5
        var left = Path()
        left.move(to: CGPoint(x: rect.minX, y: rect.minY))
        left.addArc(tangent1End: CGPoint(x: rect.minX + top, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX + top, y: rect.minY + top), radius: top)
        left.addLine(to: CGPoint(x: rect.minX + top + overlap, y: rect.minY + top))
        left.addLine(to: CGPoint(x: rect.minX + top + overlap, y: rect.minY))
        left.closeSubpath()
        var right = Path()
        right.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        right.addArc(tangent1End: CGPoint(x: rect.maxX - top, y: rect.minY),
                     tangent2End: CGPoint(x: rect.maxX - top, y: rect.minY + top), radius: top)
        right.addLine(to: CGPoint(x: rect.maxX - top - overlap, y: rect.minY + top))
        right.addLine(to: CGPoint(x: rect.maxX - top - overlap, y: rect.minY))
        right.closeSubpath()
        path.addPath(left)
        path.addPath(right)
        return path
    }
}

/// A macOS-style push button for the dark notch: a capsule, with the system accent for primary actions.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case accent, mint, neutral }
    var kind: Kind = .neutral

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, kind: kind)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let kind: PillButtonStyle.Kind
    @ViewState private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 26)
            .foregroundStyle(.white)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(Color.white.opacity(kind == .neutral ? 0.08 : 0), lineWidth: 0.5))
            .brightness(configuration.isPressed ? -0.08 : (isHovering ? 0.06 : 0))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private var fill: Color {
        switch kind {
        case .accent: Theme.accent
        case .mint: Theme.mint
        case .neutral: Color.white.opacity(0.14)
        }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 28
    var filled = false
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(filled ? Color.black : tint)
                .frame(width: size, height: size)
                .background(Circle().fill(filled ? Color.white : Theme.surface))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// One card for every empty or needs-access panel: a symbol, a title, one line of why, and the action,
/// centred like MacNotch's "Permissions Required" screens.
struct EmptyStateView<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.surface))
                .padding(.bottom, 2)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            actions()
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Theme.accent
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The music wave beside the camera, drawn like Apple's: seven thin rounded bars centred on a line,
/// taller in the middle, moving with the music's real levels when the audio tap is on and with a soft,
/// uneven motion otherwise. They rest as short dots when paused or when Reduce Motion is on.
struct EqualizerView: View {
    let isPlaying: Bool
    var tint: Color = Color(white: 0.62)
    var height: CGFloat = 14
    /// Seven bars like Apple's pill, or four for the compact wave beside the camera.
    var bars: Int = 7
    @EnvironmentObject private var spectrum: AudioSpectrum
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How tall each bar may get, so the wave keeps Apple's shape: low at the ends, high in the middle.
    private var envelope: [Double] { bars == 4 ? [0.62, 1.0, 0.86, 0.55] : [0.45, 0.72, 0.92, 1.0, 0.9, 0.7, 0.5] }
    /// Which band drives each bar: bass in the middle, treble towards the edges, like a mirrored wave.
    private var bandForBar: [Int] { bars == 4 ? [3, 0, 1, 5] : [5, 3, 1, 0, 2, 4, 6] }

    var body: some View {
        let live = spectrum.bands
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying || reduceMotion || live != nil)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: bars == 4 ? 2.2 : 1.8) {
                ForEach(0..<bars, id: \.self) { index in
                    Capsule()
                        .fill(tint)
                        .frame(width: bars == 4 ? 2.6 : 2, height: barHeight(index, t: t, live: live))
                }
            }
            .frame(height: height, alignment: .center)
            .animation(.easeOut(duration: 0.08), value: live)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int, t: TimeInterval, live: [Double]?) -> CGFloat {
        let rest: CGFloat = 2.5
        guard isPlaying, !reduceMotion else { return rest }
        let envelope = self.envelope[index]
        let level: Double
        if let live, live.count == AudioSpectrum.bandCount {
            level = live[bandForBar[index]]
        } else {
            // Three unrelated speeds per bar, so it never looks like a loop.
            let i = Double(index)
            let a = sin(t * (3.1 + i * 0.37) + i * 1.7)
            let b = sin(t * (5.3 - i * 0.29) + i * 0.6)
            let c = sin(t * (1.3 + i * 0.11) + i * 2.9)
            level = 0.5 + 0.5 * (a * 0.5 + b * 0.3 + c * 0.2)
        }
        return max(rest, CGFloat(0.18 + 0.82 * level * envelope) * height)
    }
}
