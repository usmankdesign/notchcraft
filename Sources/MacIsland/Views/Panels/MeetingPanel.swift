import AppKit
import SwiftUI

/// The Meeting tab. Before a call: start, the brief, asking across past meetings, and recent notes.
/// During: the live transcript, the copilot's answers and prompts, and your own notes, side by side.
struct MeetingPanel: View {
    @ObservedObject var vm: NotchViewModel
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        Group {
            if meeting.isRunning {
                LiveMeetingView()
            } else {
                MeetingHomeView()
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.25), value: meeting.isRunning)
    }
}

// MARK: - During the meeting

private struct LiveMeetingView: View {
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let status = meeting.status {
                Label(status, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.yellow)
                    .lineLimit(2)
            }
            HStack(alignment: .top, spacing: 12) {
                TranscriptColumn()
                    .frame(maxWidth: .infinity)
                CopilotColumn()
                    .frame(width: 270)
                NotesColumn()
                    .frame(width: 210)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            RecordingDot()
            TextField("Meeting title", text: $meeting.title)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: 320)
            if let started = meeting.startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(formatClock(context.date.timeIntervalSince(started)))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer()
            Button { meeting.copyConsent() } label: {
                Label("Let them know", systemImage: "hand.wave")
            }
            .buttonStyle(PillButtonStyle())
            .help("Copies a short note for the call's chat saying you're taking AI notes")
            Button { meeting.highlight() } label: {
                Label("Highlight", systemImage: "star")
            }
            .buttonStyle(PillButtonStyle())
            .help("Saves the last thing said")
            Button { meeting.end() } label: {
                Label("Stop & save", systemImage: "stop.fill")
            }
            .buttonStyle(PillButtonStyle(kind: .accent))
        }
    }
}

private struct TranscriptColumn: View {
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ColumnTitle("Transcript", symbol: "waveform")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        if meeting.lines.isEmpty && meeting.partial.isEmpty {
                            Text("Listening… your microphone is “You”, the call’s audio is “Them”.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.tertiary)
                        }
                        ForEach(meeting.lines) { line in
                            TranscriptRow(speaker: line.speaker, text: line.text, highlighted: meeting.highlights.contains(line))
                                .id(line.id)
                        }
                        ForEach([MeetingCopilot.Speaker.them, .you], id: \.self) { speaker in
                            if let text = meeting.partial[speaker], !text.isEmpty {
                                TranscriptRow(speaker: speaker, text: text, highlighted: false)
                                    .opacity(0.6)
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: meeting.lines.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: meeting.partial) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }
}

private struct TranscriptRow: View {
    let speaker: MeetingCopilot.Speaker
    let text: String
    let highlighted: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(speaker.rawValue)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(speaker == .you ? Theme.accent : Color(red: 0.98, green: 0.62, blue: 0.3))
                .frame(width: 34, alignment: .leading)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.92))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if highlighted {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.yellow)
            }
        }
    }
}

private struct CopilotColumn: View {
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColumnTitle("Copilot", symbol: "sparkles")
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(MeetingCopilot.QuickPrompt.allCases) { prompt in
                        Button { meeting.run(prompt) } label: {
                            Label(prompt.title, systemImage: prompt.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(Capsule().fill(Theme.surfaceStrong))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .scrollIndicators(.never)
            ScrollView {
                LazyVStack(spacing: 8) {
                    if meeting.cards.isEmpty {
                        Text(ClaudeClient.hasKey
                             ? "When they ask you something, the answer shows here and in the notch."
                             : "Add your Anthropic API key in Settings › Meetings for answers and notes.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(meeting.cards) { card in CopilotCardView(card: card) }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }
}

private struct CopilotCardView: View {
    let card: MeetingCopilot.Card
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: card.kind == .answer ? "quote.bubble.fill" : "sparkles")
                    .font(.system(size: 10))
                    .foregroundStyle(card.kind == .answer ? Color(red: 0.98, green: 0.62, blue: 0.3) : Theme.accent)
                Text(card.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if card.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button { meeting.copy(card) } label: { Image(systemName: "doc.on.doc").font(.system(size: 10)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.tertiary)
                        .help("Copy")
                }
            }
            Text(card.text.isEmpty ? "Thinking…" : card.text)
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

private struct NotesColumn: View {
    @EnvironmentObject private var meeting: MeetingCopilot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ColumnTitle("My notes", symbol: "pencil")
            ZStack(alignment: .topLeading) {
                if meeting.myNotes.isEmpty {
                    Text("Jot anything. Your points lead the notes when the meeting ends.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiary)
                        .padding(.top, 1)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $meeting.myNotes)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }
}

// MARK: - Before and after

private struct MeetingHomeView: View {
    @EnvironmentObject private var meeting: MeetingCopilot
    @EnvironmentObject private var calendar: CalendarService

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                startCard
                askCard
            }
            .frame(maxWidth: .infinity)
            recentCard
                .frame(width: 300)
        }
        .onAppear { meeting.refreshRecent() }
    }

    private var nextEvent: UpcomingEvent? {
        calendar.agenda.first { !$0.isAllDay && $0.end > Date() }
    }

    private var startCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.isSaving ? "Writing your notes…" : "Meeting copilot")
                        .font(.system(size: 15, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if meeting.isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    Button { meeting.begin() } label: {
                        Label("Start notes", systemImage: "record.circle")
                    }
                    .buttonStyle(PillButtonStyle(kind: .accent))
                }
            }
            if let saved = meeting.lastSaved {
                Button { meeting.open(saved) } label: {
                    Label("Notes saved: \(saved.title)", systemImage: "doc.text.fill")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }
            if let status = meeting.status {
                Text(status).font(.system(size: 11)).foregroundStyle(Theme.yellow).lineLimit(2)
            }
            HStack(spacing: 12) {
                Label("No bot joins", systemImage: "person.crop.circle.badge.xmark")
                Label("Transcribed on this Mac", systemImage: "lock.fill")
                Label("No audio kept", systemImage: "waveform.slash")
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.tertiary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }

    private var subtitle: String {
        if let event = nextEvent {
            let when = event.start <= Date() ? "Now" : event.start.formatted(date: .omitted, time: .shortened)
            return "\(when): \(event.title)"
        }
        return "Live transcript, answers to their questions, and notes when it ends."
    }

    private var askCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColumnTitle("Ask your meetings", symbol: "bubble.left.and.text.bubble.right")
            HStack(spacing: 8) {
                TextField("What did I promise this week?", text: $meeting.askText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit { meeting.askMeetings() }
                if meeting.isAsking {
                    ProgressView().controlSize(.mini)
                } else {
                    Button { meeting.askMeetings() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 18)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(meeting.askText.isEmpty ? Theme.tertiary : Theme.accent)
                        .disabled(meeting.askText.isEmpty)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Color.white.opacity(0.06)))
            if let answer = meeting.askAnswer, !answer.isEmpty {
                ScrollView {
                    Text(answer)
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ColumnTitle("Recent meetings", symbol: "clock.arrow.circlepath")
                Spacer()
                Button { meeting.openKnowledgeFolder() } label: { Image(systemName: "books.vertical") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondary)
                    .help("Knowledge the copilot answers from")
                Button { meeting.openMeetingsFolder() } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondary)
                    .help("All meeting notes")
            }
            if meeting.recent.isEmpty {
                Text("Your meeting notes will be listed here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(meeting.recent) { saved in
                            Button { meeting.open(saved) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(saved.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                        Text(saved.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Theme.tertiary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Theme.surface))
    }
}

private struct ColumnTitle: View {
    let title: String
    let symbol: String
    init(_ title: String, symbol: String) { self.title = title; self.symbol = symbol }

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.secondary)
            .textCase(.uppercase)
    }
}
