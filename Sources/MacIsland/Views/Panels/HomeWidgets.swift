import AppKit
import CoreAudio
import SwiftUI

extension HomeWidget {
    static let gap: CGFloat = 24

    /// The narrowest a widget can be before its text has to wrap.
    var minWidth: CGFloat {
        switch self {
        case .media: 250
        case .calendar: 225
        case .weather: 170
        case .focus: 195
        case .reminders: 190
        case .glance: 130
        case .system: 160
        case .shortcuts: 170
        case .toggles: 150
        case .aiUsage: 200
        case .lyrics: 220
        }
    }

    /// How much of the spare width a widget takes.
    var weight: CGFloat {
        switch self {
        case .media: 1.5
        case .calendar: 1.4
        case .weather: 1.0
        case .focus: 1.1
        case .reminders: 1.1
        case .glance: 0.7
        case .system: 0.9
        case .shortcuts: 1.0
        case .toggles: 0.9
        case .aiUsage: 1.0
        case .lyrics: 1.3
        }
    }

    struct Slot: Equatable {
        let widget: HomeWidget
        let width: CGFloat
    }

    /// Fits widgets into a width: keeps them in order while their minimums fit, then shares the rest by weight.
    static func layout(_ widgets: [HomeWidget], width: CGFloat) -> [Slot] {
        var chosen: [HomeWidget] = []
        var used: CGFloat = 0
        for widget in widgets {
            let extra = (chosen.isEmpty ? 0 : gap) + widget.minWidth
            if used + extra > width { break }
            chosen.append(widget)
            used += extra
        }
        guard !chosen.isEmpty else { return [] }
        let spare = max(0, width - used)
        let totalWeight = chosen.reduce(0) { $0 + $1.weight }
        return chosen.map { Slot(widget: $0, width: floor($0.minWidth + spare * $0.weight / totalWeight)) }
    }
}

// MARK: - Now Playing

/// Big artwork, the track in system type, and plain transport controls, straight on the black.
struct HomeMediaWidget: View {
    @EnvironmentObject private var media: MediaController
    static let players = ["com.apple.Music", "com.spotify.client", "com.apple.podcasts", "com.apple.TV"]

    var body: some View {
        if let track = media.nowPlaying {
            HStack(spacing: 14) {
                ArtworkView(image: media.artwork ?? media.appIcon(), size: 92, radius: 16)
                    .shadow(color: media.artworkTint.opacity(0.35), radius: 14, y: 4)
                    .onTapGesture { media.openSourceApp() }
                    .help("Open \(track.appName)")
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text(track.artist.isEmpty ? track.appName : track.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    HStack(spacing: 18) {
                        transport("backward.fill", "Previous track", size: 15) { media.previous() }
                        transport(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", size: 22) { media.playPause() }
                        transport("forward.fill", "Next track", size: 15) { media.next() }
                    }
                    .padding(.top, 8)
                    .padding(.leading, -6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        } else {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.card)
                    .frame(width: 92, height: 92)
                    .overlay(Image(systemName: "music.note").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.tertiary))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Not Playing").font(.system(size: 15, weight: .semibold))
                    Text("Start something to play").font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        ForEach(Self.players, id: \.self) { bundle in
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                                Button { media.openPlayer(bundle) } label: {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
                                }
                                .buttonStyle(PressableStyle())
                                .help("Open \(ActivityCenter.appName(bundle) ?? "")")
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func transport(_ symbol: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - Focus

/// A focus timer you set by dragging the minutes up or down, with a ring that fills as you go.
struct FocusDialWidget: View {
    @EnvironmentObject private var focus: FocusTimer
    @EnvironmentObject private var settings: SettingsStore
    @ViewState private var dragStart: Int?

    private static let presets = [15, 25, 45, 60]

    var body: some View {
        HStack(spacing: 12) {
            dial
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(focus.phase.title.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                    sessionDots
                }
                if focus.isActive {
                    HStack(spacing: 8) {
                        control("arrow.counterclockwise", "Reset") { focus.reset() }
                        control(focus.isRunning ? "pause.fill" : "play.fill", focus.isRunning ? "Pause" : "Resume", big: true) { focus.toggle() }
                        control("forward.end.fill", "Skip") { focus.skip() }
                    }
                } else {
                    HStack(spacing: 5) {
                        ForEach(Self.presets, id: \.self) { minutes in
                            Button { settings.focusMinutes = minutes } label: {
                                Text("\(minutes)")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(settings.focusMinutes == minutes ? Color.black : Color.white)
                                    .frame(width: 24, height: 22)
                                    .background(Capsule().fill(settings.focusMinutes == minutes ? tint : Theme.surfaceStrong))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    Button { focus.toggle() } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .frame(height: 26)
                            .background(Capsule().fill(tint))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// Apple Clock's timer: the ring empties as time runs out, the time sits inside it, and dragging
    /// up or down on it sets the length a minute at a time.
    private var dial: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.1), lineWidth: 5)
            Circle()
                .trim(from: 0, to: focus.isActive ? 1 - focus.progress : 1)
                .stroke(tint.opacity(focus.isActive ? 1 : 0.35), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.4), value: focus.progress)
            VStack(spacing: 0) {
                Text(formatClock(focus.isActive ? focus.remaining : TimeInterval(settings.focusMinutes * 60)))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                Text(focus.isPaused ? "Paused" : focus.isRunning ? "left" : "min")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(width: 64, height: 64)
        .contentShape(Circle())
        .gesture(minutesDrag)
        .onTapGesture { focus.toggle() }
        .help("Click to start or pause. Drag up or down to change the length.")
    }

    private var sessionDots: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(index < focus.sessionsToday % 4 || (focus.sessionsToday > 0 && focus.sessionsToday % 4 == 0) ? tint : Color.white.opacity(0.18))
                    .frame(width: 5, height: 5)
            }
        }
        .help("\(focus.sessionsToday) focus sessions today")
    }

    private func control(_ symbol: String, _ label: String, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: big ? 14 : 11, weight: .bold))
                .foregroundStyle(big ? Color.black : Color.white)
                .frame(width: big ? 34 : 28, height: big ? 34 : 28)
                .background(Circle().fill(big ? tint : Theme.surfaceStrong))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    private var tint: Color { focus.phase == .focus ? Theme.mint : Theme.blue }

    private var minutesDrag: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard !focus.isActive else { return }
                let base = dragStart ?? settings.focusMinutes
                if dragStart == nil { dragStart = base }
                let minutes = min(120, max(1, base - Int(value.translation.height / 6)))
                if minutes != settings.focusMinutes {
                    settings.focusMinutes = minutes
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            .onEnded { _ in dragStart = nil }
    }
}

// MARK: - Calendar

/// This week as a strip of days, with today's next events beneath.
struct CalendarWeekWidget: View {
    @EnvironmentObject private var calendar: CalendarService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            weekStrip
            if !calendar.hasAccess {
                Button("Show my calendar") { calendar.requestAccess() }.buttonStyle(PillButtonStyle())
            } else if calendar.events.isEmpty {
                Text("Nothing else today").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
            } else {
                ForEach(calendar.events.prefix(2)) { event in
                    HStack(spacing: 8) {
                        Capsule().fill(Color(nsColor: event.color)).frame(width: 3, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(timeRange(event)).font(.system(size: 11)).foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        if let url = event.meetingURL {
                            Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "video.fill") }
                                .buttonStyle(PillButtonStyle(kind: .accent))
                                .help("Join")
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    private var weekStrip: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: calendar.now)
        let days = (-2...4).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        return HStack(spacing: 0) {
            Text(today.formatted(.dateTime.month(.abbreviated)))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize()
                .padding(.trailing, 8)
            ForEach(days, id: \.self) { day in
                let isToday = cal.isDate(day, inSameDayAs: today)
                VStack(spacing: 2) {
                    Text(day.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isToday ? Theme.accent : Theme.tertiary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.system(size: 13, weight: isToday ? .bold : .medium, design: .rounded))
                        .foregroundStyle(isToday ? Color.white : Theme.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(isToday ? Theme.accent : Color.clear))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func timeRange(_ event: UpcomingEvent) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return event.start <= calendar.now ? "Now · until \(end)" : "\(start) – \(end)"
    }
}

// MARK: - Reminders

/// Apple Reminders: tick one off, or type a new one and press Return.
struct RemindersWidget: View {
    @EnvironmentObject private var reminders: RemindersStore
    @ViewState private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Reminders").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                Spacer()
                if reminders.hasAccess {
                    Text("\(reminders.items.count)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(Theme.orange)
                }
            }
            if !reminders.hasAccess {
                Text("See and tick off your Reminders here").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                Spacer(minLength: 0)
                Button("Allow") { reminders.requestAccess() }.buttonStyle(PillButtonStyle())
            } else {
                ForEach(reminders.items.prefix(3)) { item in
                    HStack(spacing: 8) {
                        Button { reminders.complete(item) } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 15))
                                .foregroundStyle(Color(nsColor: item.color))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("Complete \(item.title)")
                        Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let due = item.due {
                            Text(due.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                                .font(.system(size: 10)).foregroundStyle(due < Date() ? Theme.red : Theme.tertiary)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.orange)
                    TextField("New reminder", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .onSubmit {
                            reminders.add(draft)
                            draft = ""
                        }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Picks where sound plays: speakers, AirPods, a display, AirPlay.
struct OutputPicker: View {
    @ViewState private var outputs: [AudioOutputs.Output] = []
    @ViewState private var current: AudioDeviceID = 0

    var body: some View {
        Menu {
            ForEach(outputs) { output in
                Button {
                    AudioOutputs.select(output.id)
                    current = output.id
                } label: {
                    if output.id == current { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                }
            }
        } label: {
            Image(systemName: "airplayaudio").font(.system(size: 14, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose where sound plays")
        .onAppear {
            outputs = AudioOutputs.all()
            current = AudioOutputs.current()
        }
    }
}
