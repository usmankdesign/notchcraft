import AppKit
import SwiftUI

/// How another app's notification shows in the closed notch: the app's icon on the left, something
/// about that app on the right, and one line of the notification under the camera.
enum AppNoticeStyle {
    enum Accessory: Equatable {
        /// The sender's initials in a circle, for chat apps, where the title is a person or a group.
        case avatar(String, Color)
        /// A symbol about the kind of app, with how many came in the last minute when it's more than one.
        case symbol(String, Color, Int)
        /// Only a count, for apps with nothing better to say.
        case count(Int)
        /// "now", when there's one notification from an app we know nothing about.
        case now
        /// The music's live wave, for a song change.
        case wave

        var width: CGFloat {
            switch self {
            case .avatar: 22
            case .symbol(_, _, let count): 16 + (count > 1 ? 4 + NotchViewModel.width("\(count)", size: 11, weight: .bold) : 0)
            case .count(let count): max(20, NotchViewModel.width("\(count)", size: 11, weight: .bold) + 12)
            case .now: NotchViewModel.width("now", size: 11, weight: .semibold)
            case .wave: 24
            }
        }
    }

    private static let chat: [String: Color] = [
        "net.whatsapp.WhatsApp": Color(red: 0.15, green: 0.83, blue: 0.40),
        "com.apple.MobileSMS": Color(nsColor: .systemGreen),
        "ru.keepcoder.Telegram": Color(red: 0.16, green: 0.63, blue: 0.91),
        "org.telegram.desktop": Color(red: 0.16, green: 0.63, blue: 0.91),
        "com.tinyspeck.slackmacgap": Color(red: 0.88, green: 0.12, blue: 0.35),
        "com.hnc.Discord": Color(red: 0.35, green: 0.40, blue: 0.95),
        "org.whispersystems.signal-desktop": Color(red: 0.23, green: 0.46, blue: 0.94),
        "com.facebook.archon": Color(red: 0.0, green: 0.52, blue: 1.0),
        "com.microsoft.teams2": Color(red: 0.38, green: 0.39, blue: 0.80),
        "com.microsoft.teams": Color(red: 0.38, green: 0.39, blue: 0.80),
        "us.zoom.xos": Color(red: 0.18, green: 0.55, blue: 1.0),
        "com.linkedin.LinkedIn": Color(red: 0.04, green: 0.40, blue: 0.76),
    ]

    private static let kinds: [String: (String, Color)] = [
        "com.apple.mail": ("envelope.fill", Color(nsColor: .systemBlue)),
        "com.microsoft.Outlook": ("envelope.fill", Color(nsColor: .systemBlue)),
        "com.readdle.SparkDesktop": ("envelope.fill", Color(nsColor: .systemBlue)),
        "com.superhuman.electron": ("envelope.fill", Color(nsColor: .systemPurple)),
        "com.apple.iCal": ("calendar", Color(nsColor: .systemRed)),
        "com.apple.reminders": ("checklist", Color(nsColor: .systemOrange)),
        "com.apple.FaceTime": ("video.fill", Color(nsColor: .systemGreen)),
        "com.apple.Music": ("music.note", Color(nsColor: .systemPink)),
        "com.spotify.client": ("music.note", Color(nsColor: .systemGreen)),
        "com.apple.Photos": ("photo.fill", Color(nsColor: .systemYellow)),
        "com.apple.findmy": ("location.fill", Color(nsColor: .systemGreen)),
        "com.apple.Home": ("house.fill", Color(nsColor: .systemOrange)),
        "com.apple.Passwords": ("key.fill", Color(nsColor: .systemBlue)),
        "com.apple.AppStore": ("arrow.down.app.fill", Color(nsColor: .systemBlue)),
        "com.apple.systempreferences": ("gearshape.fill", .white),
        "com.apple.ScreenTimeAgent": ("hourglass", Color(nsColor: .systemPurple)),
        "com.apple.wallet": ("creditcard.fill", .white),
        "com.figma.Desktop": ("bubble.left.and.text.bubble.right.fill", Color(nsColor: .systemPurple)),
        "com.github.GitHubClient": ("arrow.triangle.pull", .white),
        "com.anthropic.claudefordesktop": ("sparkles", Color(red: 0.85, green: 0.47, blue: 0.34)),
        "com.google.Chrome": ("globe", .white),
        "com.apple.Safari": ("safari.fill", Color(nsColor: .systemBlue)),
        "notion.id": ("doc.text.fill", .white),
        "com.linear": ("checkmark.circle.fill", Color(nsColor: .systemIndigo)),
    ]

    static func accessory(for notice: NoticeCenter.Notice) -> Accessory {
        if notice.isMedia { return .wave }
        let bundle = notice.bundleID ?? ""
        if notice.bundleID == nil {
            // MacIsland's own alerts (a timer, a device, a reminder to stand): the symbol on the right
            // when a picture takes the left, otherwise "now".
            return notice.image != nil ? .symbol(notice.symbol, Theme.tint(notice.tint), 1) : .now
        }
        if let tint = chat[bundle] {
            return .avatar(initials(notice.title), tint)
        }
        if let kind = kinds[bundle] {
            return .symbol(kind.0, kind.1, notice.count)
        }
        return notice.count > 1 ? .count(notice.count) : .now
    }

    /// "Ayesha Khan" → "AK", "Design team" → "DT", "+92 300…" → the phone symbol's stand-in "#".
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }
        return letters.isEmpty ? "#" : letters.joined()
    }

    /// The one line under the camera: who or what in bold, then what it says.
    static func line(for notice: NoticeCenter.Notice) -> (title: String, text: String) {
        let text = (notice.detail ?? "").replacingOccurrences(of: "\n", with: " ")
        if text == notice.source { return (notice.title, "") }
        return (notice.title, text)
    }
}

/// The right-hand side of an app notification in the closed notch.
struct AppNoticeAccessory: View {
    let notice: NoticeCenter.Notice
    @ViewState private var shown = false

    var body: some View {
        content
            .scaleEffect(shown ? 1 : 0.4)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(duration: 0.45, bounce: 0.45).delay(0.08)) { shown = true }
            }
    }

    @ViewBuilder private var content: some View {
        switch AppNoticeStyle.accessory(for: notice) {
        case .avatar(let initials, let tint):
            // A contact-style avatar: the app's colour, a soft top light, a hairline edge.
            Text(initials)
                .font(.system(size: initials.count > 1 ? 9 : 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    Circle().fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                )
                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                .overlay(alignment: .topTrailing) {
                    if notice.count > 1 { CountBadge(count: notice.count).offset(x: 6, y: -5) }
                }
        case .symbol(let symbol, let tint, let count):
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .frame(width: 16)
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                }
            }
        case .count(let count):
            CountBadge(count: count)
        case .now:
            Text("now")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
        case .wave:
            NoticeWave()
        }
    }
}

/// The live music wave, in the artwork's colour, for song changes.
private struct NoticeWave: View {
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        EqualizerView(
            isPlaying: media.isPlaying,
            tint: settings.waveUsesArtworkColor ? media.artworkTint : Color(white: 0.62),
            height: 12,
            bars: 4
        )
        .frame(width: 24)
    }
}

/// The red count, like an app icon's badge.
private struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 3.5)
            .frame(minWidth: 13, minHeight: 13)
            .background(Capsule().fill(Theme.red))
            .overlay(Capsule().stroke(Color.black, lineWidth: 1.5))
    }
}

/// The notification's app icon on the left, with a little pop as it lands.
struct AppNoticeIcon: View {
    let notice: NoticeCenter.Notice
    @ViewState private var shown = false

    var body: some View {
        Group {
            if let icon = notice.image, notice.bundleID != nil, !notice.isMedia {
                // An app's own icon already has its shape.
                Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else if let picture = notice.image {
                // Album art or a picture: filled and rounded like a tiny app icon.
                Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            } else {
                // MacIsland's own alerts: the symbol on a tile in its colour, like a system app's icon.
                let tint = notice.tint == .white ? Color(white: 0.3) : Theme.tint(notice.tint)
                Image(systemName: notice.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                        .fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
            }
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .scaleEffect(shown ? 1 : 0.5)
        .opacity(shown ? 1 : 0)
        .onAppear {
            withAnimation(.spring(duration: 0.45, bounce: 0.4)) { shown = true }
        }
    }
}

/// The notification under the camera: who or what in white, then what it says, on one line.
/// A long one glides along after a moment instead of being cut off, with soft edges.
struct AppNoticeLine: View {
    let notice: NoticeCenter.Notice
    @ViewState private var shown = false

    var body: some View {
        let line = AppNoticeStyle.line(for: notice)
        GlideLine {
            HStack(spacing: 6) {
                Text(line.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                if !line.text.isEmpty {
                    Text(line.text)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
            }
        }
        .offset(y: shown ? 0 : 5)
        .opacity(shown ? 1 : 0)
        .blur(radius: shown ? 0 : 3)
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.2).delay(0.1)) { shown = true }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One line that's centred when it fits and glides when it doesn't, fading at both edges.
struct GlideLine<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewState private var contentWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let overflow = contentWidth - proxy.size.width
            let glides = overflow > 1 && !reduceMotion
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !glides)) { context in
                HStack(spacing: 32) {
                    measured
                    if glides { content().fixedSize() }
                }
                .offset(x: glides ? -offset(context.date, travel: contentWidth + 32) : 0)
                .frame(width: proxy.size.width, alignment: glides ? .leading : .center)
            }
            .mask {
                if glides {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07),
                                           .init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    Color.black
                }
            }
        }
        .frame(height: 16)
        .clipped()
    }

    private var measured: some View {
        content()
            .fixedSize()
            .background(GeometryReader { inner in
                Color.clear
                    .onAppear { contentWidth = inner.size.width }
                    .onChange(of: inner.size.width) { _, width in contentWidth = width }
            })
    }

    /// Holds for a beat so the start can be read, glides at 34 points a second, and loops seamlessly.
    private func offset(_ date: Date, travel: CGFloat) -> CGFloat {
        let speed: CGFloat = 34, pause: Double = 1.4
        let cycle = Double(travel / speed) + pause
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : CGFloat(t - pause) * speed
    }
}
