import AppKit
import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.353, blue: 0.122)   // #FF5A1F
    static let mint = Color(red: 0.486, green: 0.878, blue: 0.639)   // #7CE0A3
    static let surface = Color.white.opacity(0.08)
    static let surfaceStrong = Color.white.opacity(0.15)
    static let secondary = Color.white.opacity(0.66)
    static let tertiary = Color.white.opacity(0.48)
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
        .buttonStyle(.plain)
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
