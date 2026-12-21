import AppKit
import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.353, blue: 0.122)   // #FF5A1F
    static let mint = Color(red: 0.486, green: 0.878, blue: 0.639)   // #7CE0A3
    static let surface = Color.white.opacity(0.08)
    static let surfaceStrong = Color.white.opacity(0.15)
    static let secondary = Color.white.opacity(0.66)
    static let tertiary = Color.white.opacity(0.48)
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)       // iOS system red, dark
    static let blue = Color(red: 0.04, green: 0.52, blue: 1.0)      // iOS system blue, dark
    static let yellow = Color(red: 1.0, green: 0.84, blue: 0.04)
    static let card = Color.white.opacity(0.075)

    static func tint(_ tint: NoticeCenter.NoticeTint) -> Color {
        switch tint {
        case .accent: accent
        case .mint: mint
        case .blue: blue
        case .red: red
        case .yellow: yellow
        }
    }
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

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 0.5))
    }
}

/// A thin level meter, used for volume and brightness.
struct LevelBar: View {
    let level: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(Color.white).frame(width: max(3, proxy.size.width * level))
            }
        }
        .animation(.spring(duration: 0.25, bounce: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// An iOS-style segmented control.
struct SegmentedPicker<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option in
                Button {
                    withAnimation(.spring(duration: 0.3, bounce: 0.15)) { selection = option.0 }
                } label: {
                    Text(option.1)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selection == option.0 ? Color.black : Theme.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if selection == option.0 {
                                Capsule().fill(Color.white).matchedGeometryEffect(id: "segment", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.0 ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.surface))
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
        let bottom = min(bottomRadius, rect.height / 2, (rect.width - top * 2) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        // Continuous corners: the curve starts further along each edge and eases in, like Apple's squircles.
        let reach = min(bottom * 1.28, (rect.width - top * 2) / 2, rect.height)
        let handle = reach * 0.62
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - reach))
        path.addCurve(to: CGPoint(x: rect.minX + top + reach, y: rect.maxY),
                      control1: CGPoint(x: rect.minX + top, y: rect.maxY - reach + handle),
                      control2: CGPoint(x: rect.minX + top + reach - handle, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - reach, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - reach),
                      control1: CGPoint(x: rect.maxX - top - reach + handle, y: rect.maxY),
                      control2: CGPoint(x: rect.maxX - top, y: rect.maxY - reach + handle))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case accent, mint, neutral }
    var kind: Kind = .neutral

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 30)
            .foregroundStyle(kind == .neutral ? Color.white : Color.black)
            .background(Capsule().fill(fill))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(Capsule())
    }

    private var fill: Color {
        switch kind {
        case .accent: Theme.accent
        case .mint: Theme.mint
        case .neutral: Theme.surfaceStrong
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

struct EmptyStateView<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 54, height: 54)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Theme.surface))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            actions()
        }
        .frame(maxHeight: .infinity)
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

/// Four bars that move while music plays and rest when it doesn't, or when Reduce Motion is on.
struct EqualizerView: View {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = t * (2.3 + Double(index) * 0.65) + Double(index) * 1.3
                    let level = (isPlaying && !reduceMotion) ? 0.3 + 0.7 * abs(sin(phase)) : 0.4
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 3, height: 14 * level)
                }
            }
            .frame(height: 14, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}
