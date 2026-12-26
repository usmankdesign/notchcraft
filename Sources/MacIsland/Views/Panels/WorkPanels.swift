import AppKit
import SwiftUI

// MARK: - Shared bits

/// "now", "6 min", "7 hr", "25 days".
func shortAge(_ date: Date, now: Date = Date()) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    if seconds < 60 { return "now" }
    if seconds < 3600 { return "\(Int(seconds / 60)) min" }
    if seconds < 86400 { return "\(Int(seconds / 3600)) hr" }
    let days = Int(seconds / 86400)
    return days == 1 ? "1 day" : "\(days) days"
}

/// "820", "19.6k", "1.2M".
func shortCount(_ value: Int) -> String {
    if value < 1000 { return "\(value)" }
    if value < 1_000_000 { return String(format: value < 10_000 ? "%.1fk" : "%.0fk", Double(value) / 1000) }
    return String(format: "%.1fM", Double(value) / 1_000_000)
}

/// A filter capsule with a count, like MacNotch's "All agents 6 · Claude Code 4".
struct FilterChip: View {
    let title: String
    var symbol: String? = nil
    let count: Int?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 11.5, weight: .semibold))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isOn ? Color.black.opacity(0.55) : Theme.tertiary)
                }
            }
            .foregroundStyle(isOn ? Color.black : .white)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(isOn ? Color.white : Theme.surface))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

/// A small label like "Opus 4.5" or "main".
struct TagLabel: View {
    let text: String
    var tint: Color = Theme.accent

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(tint.opacity(0.16)))
            .lineLimit(1)
    }
}

// MARK: - AI Coding

struct CodingPanel: View {
    @EnvironmentObject private var coding: CodingSessions
    @ViewState private var filter: CodingSessions.Agent?
    @ViewState private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                FilterChip(title: "All agents", symbol: "person.2.fill", count: coding.count(for: nil), isOn: filter == nil) { filter = nil }
                ForEach(CodingSessions.Agent.allCases) { agent in
                    FilterChip(title: agent.title, symbol: agent.symbol, count: coding.count(for: agent), isOn: filter == agent) { filter = agent }
                }
                Spacer()
                HStack(spacing: 4) {
                    Circle().fill(coding.activeCount > 0 ? Theme.mint : Theme.tertiary).frame(width: 6, height: 6)
                    Text("\(coding.activeCount) active").font(.system(size: 11, weight: .semibold)).foregroundStyle(coding.activeCount > 0 ? Theme.mint : Theme.secondary)
                }
                IconButton(symbol: "arrow.clockwise", label: "Refresh", size: 24) { coding.refresh() }
                    .rotationEffect(.degrees(coding.isLoading ? 360 : 0))
                    .animation(coding.isLoading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: coding.isLoading)
            }
            let list = coding.sessions.filter { filter == nil || $0.agent == filter }
            if list.isEmpty {
                EmptyStateView(symbol: "chevron.left.forwardslash.chevron.right",
                               title: coding.isLoading ? "Reading your sessions…" : "No coding sessions yet",
                               message: "Sessions from Claude Code and Codex on this Mac show here, newest first. Click one to read it or pick it up in Terminal.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(list) { session in row(session) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .onAppear { coding.refreshIfStale() }
    }

    private func row(_ session: CodingSessions.Session) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: session.agent.symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(session.agent.tint)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(session.agent.tint.opacity(0.16)))
                if session.isActive {
                    Circle().fill(Theme.mint).frame(width: 8, height: 8).overlay(Circle().stroke(Color.black, lineWidth: 1.5)).offset(x: 2, y: 2)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if let model = session.model { TagLabel(text: model, tint: Theme.orange) }
                    TagLabel(text: session.agent.title, tint: Theme.blue)
                }
                Text(session.title).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if hovered == session.id {
                IconButton(symbol: "terminal", label: "Resume in Terminal", size: 24) { coding.resume(session) }
                IconButton(symbol: "text.page", label: "Read the conversation", size: 24) { openTranscript(session) }
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(shortAge(session.updated)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.secondary)
                    Text("\(session.messages) msgs" + (session.tokens > 0 ? " · \(shortCount(session.tokens)) tok" : ""))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(hovered == session.id ? Theme.surface : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? session.id : (hovered == session.id ? nil : hovered) }
        .onTapGesture { openTranscript(session) }
        .contextMenu {
            Button("Read the Conversation") { openTranscript(session) }
            Button("Resume in Terminal") { coding.resume(session) }
            if session.cwd != nil { Button("Show Folder in Finder") { coding.revealFolder(session) } }
        }
    }

    private func openTranscript(_ session: CodingSessions.Session) {
        PanelWindows.shared.showTranscript(session, coding: coding)
    }
}

/// Every recent session on the left, the chosen one's conversation on the right, and Resume in Terminal.
struct CodingTranscriptView: View {
    @EnvironmentObject private var coding: CodingSessions
    @ViewState var selection: String?
    @ViewState private var messages: [CodingSessions.Message] = []
    @ViewState private var loading = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 260)
            Rectangle().fill(Theme.separator).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 28)
        .foregroundStyle(.white)
        .background(Color.black)
        .onAppear { coding.refreshIfStale(); load() }
        .onChange(of: selection) { _, _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: .macislandSelectSession)) { note in
            if let id = note.object as? String { selection = id }
        }
    }

    private var current: CodingSessions.Session? { coding.sessions.first { $0.id == selection } }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.tertiary).padding(.horizontal, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(coding.sessions) { session in
                        Button { selection = session.id } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(session.title).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(selection == session.id ? Theme.surfaceStrong : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private var detail: some View {
        if let session = current {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(session.project).font(.system(size: 15, weight: .semibold))
                    TagLabel(text: session.agent.title, tint: Theme.blue)
                    if let model = session.model { TagLabel(text: model, tint: Theme.orange) }
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(session.isActive ? Theme.mint : Theme.blue).frame(width: 6, height: 6)
                        Text(session.isActive ? "Working" : "Waiting").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                Rectangle().fill(Theme.separator).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(messages) { message in bubble(message).id(message.id) }
                        }
                        .padding(18)
                        .textSelection(.enabled)
                    }
                    .overlay { if loading { ProgressView().controlSize(.small) } }
                    .onChange(of: messages) { _, list in
                        if let last = list.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                Rectangle().fill(Theme.separator).frame(height: 1)
                HStack {
                    Text("Read-only · \(session.messages) messages" + (session.tokens > 0 ? " · \(shortCount(session.tokens)) tokens" : ""))
                        .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                    Spacer()
                    if session.cwd != nil {
                        Button("Show Folder") { coding.revealFolder(session) }.buttonStyle(PillButtonStyle())
                    }
                    Button { coding.resume(session) } label: { Label("Resume in Terminal", systemImage: "terminal") }
                        .buttonStyle(PillButtonStyle(kind: .accent))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
        } else {
            EmptyStateView(symbol: "text.page", title: "Pick a session", message: "Its conversation shows here, read-only.")
        }
    }

    private func bubble(_ message: CodingSessions.Message) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: message.role == .user ? "person.fill" : (message.role == .tool ? "wrench.and.screwdriver.fill" : "sparkle"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(message.role == .user ? Theme.blue : (message.role == .tool ? Theme.tertiary : Theme.orange))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.surface))
            messageText(message)
                .font(message.role == .tool ? .system(size: 11, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(message.role == .tool ? Theme.secondary : .white)
                .lineLimit(message.role == .tool ? 2 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func messageText(_ message: CodingSessions.Message) -> Text {
        if message.role != .tool,
           let styled = try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(styled)
        }
        return Text(message.text)
    }

    private func load() {
        guard let session = current else { messages = []; return }
        loading = true
        Task {
            let list = await CodingSessions.transcript(for: session)
            messages = list
            loading = false
        }
    }
}

// MARK: - Pull requests

struct PullRequestsPanel: View {
    @EnvironmentObject private var pulls: PullRequests
    @ViewState private var mode = 0

    var body: some View {
        if pulls.connected.isEmpty {
            EmptyStateView(symbol: "key.fill", title: "Connect providers",
                           message: "Add a personal access token for GitHub, GitLab or Bitbucket in Settings to see pull requests waiting for your review, yours, and their pipelines.") {
                Button("Open Settings") {
                    NotificationCenter.default.post(name: .macislandOpenSettings, object: nil)
                    NotificationCenter.default.post(name: .macislandShowPane, object: SettingsPane.pulls.rawValue)
                }
                .buttonStyle(PillButtonStyle(kind: .accent))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    FilterChip(title: "To review", symbol: "eye.fill", count: pulls.toReview.count, isOn: mode == 0) { mode = 0 }
                    FilterChip(title: "Yours", symbol: "person.fill", count: pulls.mine.count, isOn: mode == 1) { mode = 1 }
                    FilterChip(title: "Pipelines", symbol: "arrow.triangle.branch", count: pulls.pipelines.count, isOn: mode == 2) { mode = 2 }
                    Spacer()
                    ForEach(PullRequests.Provider.allCases.filter { pulls.connected.contains($0) }) { provider in
                        TagLabel(text: provider.title, tint: pulls.errors[provider] == nil ? Theme.mint : Theme.red)
                            .help(pulls.errors[provider] ?? "Connected")
                    }
                    IconButton(symbol: "arrow.clockwise", label: "Refresh", size: 24) { pulls.refresh() }
                }
                let list = mode == 0 ? pulls.toReview : (mode == 1 ? pulls.mine : pulls.pipelines)
                if list.isEmpty {
                    EmptyStateView(symbol: mode == 2 ? "arrow.triangle.branch" : "checkmark.seal.fill",
                                   title: pulls.isLoading ? "Checking…" : (mode == 0 ? "Nothing to review" : (mode == 1 ? "No open pull requests" : "No pipelines running")),
                                   message: mode == 0 ? "Pull requests that ask for your review show here." : "Your open pull requests and their checks show here.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(list) { item in row(item) }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
    }

    private func row(_ item: PullRequests.Item) -> some View {
        Button {
            if let url = item.url { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.isMine ? item.ci.symbol : "arrow.triangle.pull")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color(item))
                    .symbolEffect(.pulse, isActive: item.ci == .running)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Text("\(item.repo) #\(item.number)").font(.system(size: 10.5)).foregroundStyle(Theme.secondary).lineLimit(1)
                        if let branch = item.branch { TagLabel(text: branch, tint: Theme.blue) }
                        if !item.isMine, !item.author.isEmpty { Text("by \(item.author)").font(.system(size: 10.5)).foregroundStyle(Theme.tertiary) }
                    }
                }
                Spacer(minLength: 8)
                if item.isMine { Text(item.ci.title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(color(item)) }
                if let updated = item.updated { Text(shortAge(updated)).font(.system(size: 10.5)).foregroundStyle(Theme.tertiary) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func color(_ item: PullRequests.Item) -> Color {
        guard item.isMine else { return Theme.accent }
        switch item.ci {
        case .none: return Theme.tertiary
        case .running: return Theme.orange
        case .passing: return Theme.mint
        case .failing: return Theme.red
        }
    }
}

// MARK: - Health

struct HealthPanel: View {
    @EnvironmentObject private var health: HealthTracker
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            today.frame(width: 210)
            rings.frame(width: 300)
            Group {
                if health.exercise != nil { exerciseView } else { breaks }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var today: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(health.currentSit >= 60 ? "Sitting for \(formatMinutes(health.currentSit))" : "Just started")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(health.currentSit >= TimeInterval(settings.breakEveryMinutes * 60) ? Theme.orange : Theme.secondary)
            Text("TODAY").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.tertiary)
            stat("figure.walk.motion", "Active", formatMinutes(health.today.active))
            stat("chair.fill", "Longest sit", formatMinutes(health.today.longestSit))
            stat("figure.stand", "Breaks", "\(health.today.breaks)")
            stat("wind", "Mindful", "\(health.today.mindful)")
            Spacer(minLength: 0)
        }
    }

    private func stat(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.secondary).frame(width: 16)
            Text(title).font(.system(size: 12))
            Spacer()
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }

    private var breakGoal: Int { max(1, Int(health.today.active / 3600) + 1) }

    private var rings: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 10) {
                ZStack {
                    ring(health.today.active / (6 * 3600), Theme.mint, 96)
                    ring(Double(health.today.water) / Double(max(1, settings.waterGoal)), Theme.blue, 70)
                    ring(Double(health.today.breaks) / Double(breakGoal), Color(nsColor: .systemPurple), 44)
                }
                .frame(width: 104, height: 104)
                HStack(spacing: 6) {
                    ForEach(Array(health.week.enumerated()), id: \.offset) { _, entry in
                        VStack(spacing: 3) {
                            Text(entry.date.formatted(.dateTime.weekday(.narrow))).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.tertiary)
                            Circle()
                                .fill(health.metGoals(entry.day) ? Theme.mint : Theme.surfaceStrong)
                                .frame(width: 7, height: 7)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                legend(Theme.mint, "Active", formatMinutes(health.today.active))
                legend(Theme.blue, "Water", "\(health.today.water)/\(settings.waterGoal)")
                legend(Color(nsColor: .systemPurple), "Breaks", "\(health.today.breaks)/\(breakGoal)")
                HStack(spacing: 3) {
                    ForEach(0..<settings.waterGoal, id: \.self) { index in
                        Image(systemName: index < health.today.water ? "drop.fill" : "drop")
                            .font(.system(size: 9))
                            .foregroundStyle(index < health.today.water ? Theme.blue : Theme.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    IconButton(symbol: "minus", label: "One glass less", size: 22) { health.addWater(-1) }
                    Button { health.addWater() } label: { Label("Glass", systemImage: "drop.fill") }
                        .buttonStyle(PillButtonStyle(kind: .accent))
                }
            }
        }
    }

    private func ring(_ value: Double, _ tint: Color, _ size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: 9)
            Circle()
                .trim(from: 0, to: min(1, max(0.001, value)))
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(.spring(duration: 0.6), value: value)
    }

    private func legend(_ tint: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(title).font(.system(size: 11.5))
            Spacer(minLength: 4)
            Text(value).font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .frame(width: 140)
    }

    private var breaks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TAKE A BREAK").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.tertiary)
            ForEach(HealthTracker.Exercise.allCases) { exercise in
                Button { health.begin(exercise) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: exercise.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tint(exercise))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(tint(exercise).opacity(0.18)))
                        Text(exercise.title).font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(exercise.detail).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        Image(systemName: "play.circle.fill").font(.system(size: 15)).foregroundStyle(tint(exercise))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Theme.card))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private var exerciseView: some View {
        let exercise = health.exercise ?? .move
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(tint(exercise).opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: health.exerciseProgress)
                    .stroke(tint(exercise), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if exercise == .breathe {
                    Circle()
                        .fill(tint(exercise).opacity(0.35))
                        .scaleEffect(breathScale)
                        .padding(14)
                        .animation(.easeInOut(duration: 4), value: breathScale)
                }
                Text(formatClock(health.exerciseRemaining))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 8) {
                Label(exercise.title, systemImage: exercise.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint(exercise))
                Text(health.exerciseStep)
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.opacity)
                    .animation(.easeInOut, value: health.exerciseStep)
                Button("Stop") { health.endExercise() }.buttonStyle(PillButtonStyle())
            }
            Spacer(minLength: 0)
        }
    }

    /// Box breathing: grow while breathing in, hold big, shrink breathing out, hold small.
    private var breathScale: CGFloat {
        let elapsed = HealthTracker.Exercise.breathe.seconds - health.exerciseRemaining
        switch Int(elapsed / 4) % 4 {
        case 0, 1: return 1
        default: return 0.35
        }
    }

    private func tint(_ exercise: HealthTracker.Exercise) -> Color {
        switch exercise {
        case .move: Theme.mint
        case .breathe: Color(nsColor: .systemPurple)
        case .stretch: Theme.orange
        case .eyes: Color(nsColor: .systemTeal)
        }
    }

    private func formatMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

// MARK: - Live Activities

/// Everything running in the closed notch now, with Focus to keep one there.
struct LiveActivitiesPanel: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var focus: ActivityFocus
    @EnvironmentObject private var media: MediaController
    @EnvironmentObject private var timers: QuickTimers
    @EnvironmentObject private var pomodoro: FocusTimer
    @EnvironmentObject private var activities: ActivityCenter

    var body: some View {
        let list = vm.ongoingActivities.filter { $0.focusKey != nil }
        if list.isEmpty {
            EmptyStateView(symbol: "bolt.fill", title: "Nothing running", message: "Music, timers, calls, agents and other apps' live activities show here. Focus one to keep it in the notch while it runs.")
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(list.enumerated()), id: \.offset) { index, activity in
                        card(activity, isFirst: index == 0)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func card(_ activity: LiveActivity, isFirst: Bool) -> some View {
        let key = activity.focusKey ?? ""
        let focused = focus.key == key
        let info = describe(activity)
        return HStack(spacing: 10) {
            Group {
                if let image = info.image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: info.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(info.tint)
                }
            }
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Theme.surface))
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(info.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(isFirst ? "In the notch now" : (info.subtitle ?? "Waiting its turn"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(isFirst ? Theme.mint : Theme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(focused ? "Unfocus" : "Focus") { focus.toggle(key) }
                .buttonStyle(PillButtonStyle(kind: focused ? .accent : .neutral))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(focused ? Theme.accent : .clear, lineWidth: 1))
    }

    private func describe(_ activity: LiveActivity) -> (title: String, subtitle: String?, symbol: String, tint: Color, image: NSImage?) {
        switch activity {
        case .media:
            return ("Now Playing", media.nowPlaying.map { "\($0.title) · \($0.artist)" }, "music.note", Theme.accent, media.artwork)
        case .focus:
            return (pomodoro.phase.title, formatClock(pomodoro.remaining) + " left", "brain.head.profile", Theme.mint, nil)
        case .timer:
            let next = timers.nextToFinish
            return ("Timer", next.map { formatClock($0.remaining(at: timers.tick)) + " left" }, "timer", Theme.orange, nil)
        case .agent(let count):
            return ("Agent requests", "\(count) waiting for you", "terminal.fill", Theme.mint, nil)
        case .copilot:
            return ("Meeting notes", "Listening", "waveform.badge.mic", Theme.red, nil)
        case .meeting(let minutes):
            return ("Next event", "In \(minutes) min", "calendar", Theme.red, nil)
        case .lowBattery(let level):
            return ("Battery", "\(level)%", "battery.25percent", Theme.red, nil)
        case .app(let app):
            return (app.title, app.subtitle, app.symbol, Theme.tint(app.tint), app.appIcon)
        default:
            return ("Activity", nil, "bolt.fill", .white, nil)
        }
    }
}
