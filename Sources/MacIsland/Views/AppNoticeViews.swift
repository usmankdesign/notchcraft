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

        var width: CGFloat {
            switch self {
            case .avatar: 20
            case .symbol(_, _, let count): 16 + (count > 1 ? 4 + NotchViewModel.width("\(count)", size: 11, weight: .bold) : 0)
            case .count(let count): max(20, NotchViewModel.width("\(count)", size: 11, weight: .bold) + 12)
            case .now: NotchViewModel.width("now", size: 11, weight: .semibold)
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
        let bundle = notice.bundleID ?? ""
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

    var body: some View {
        switch AppNoticeStyle.accessory(for: notice) {
        case .avatar(let initials, let tint):
            Text(initials)
                .font(.system(size: initials.count > 1 ? 8.5 : 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(tint.gradient))
                .overlay(alignment: .topTrailing) {
                    if notice.count > 1 {
                        Text("\(notice.count)")
                            .font(.system(size: 7.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 11, minHeight: 11)
                            .background(Capsule().fill(Theme.red))
                            .offset(x: 5, y: -4)
                    }
                }
        case .symbol(let symbol, let tint, let count):
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 16)
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
        case .count(let count):
            Text("\(count)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 16)
                .background(Capsule().fill(Theme.red))
        case .now:
            Text("now")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
    }
}

/// The notification's one line under the camera.
struct AppNoticeLine: View {
    let notice: NoticeCenter.Notice

    var body: some View {
        let line = AppNoticeStyle.line(for: notice)
        HStack(spacing: 6) {
            Text(line.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .layoutPriority(1)
            if !line.text.isEmpty {
                Text(line.text)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity)
    }
}
