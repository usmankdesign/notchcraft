import AppKit
import AVFoundation
import CoreAudio
import Speech

/// The meeting copilot: notes and live help for calls, in the notch.
///
/// Before a meeting it briefs you from your past meetings with the same people. During it, it
/// transcribes on this Mac (your microphone as "You", the call's audio as "Them"), answers the
/// client's questions as they're asked, runs quick prompts, keeps highlights and your own notes.
/// Afterwards it turns your notes and the transcript into meeting notes and saves them as Markdown
/// in Documents/MacIsland/Meetings, where they become memory for the next meeting.
///
/// No bot joins the call and no audio is kept. Transcription runs on the Mac; only text goes to
/// Claude, and only with the person's own API key.
@MainActor
final class MeetingCopilot: ObservableObject {
    enum Speaker: String { case you = "You", them = "Them" }

    struct Line: Identifiable, Equatable {
        let id = UUID()
        let speaker: Speaker
        let text: String
        let at: Date
    }

    struct Card: Identifiable, Equatable {
        enum Kind: Equatable { case answer, prompt, note }
        let id = UUID()
        let kind: Kind
        let title: String
        var text: String
        var isLoading: Bool
        let at: Date
    }

    struct SavedMeeting: Identifiable, Equatable {
        var id: URL { url }
        let url: URL
        let title: String
        let date: Date
    }

    enum QuickPrompt: String, CaseIterable, Identifiable {
        case answer, summary, reply, questions, actions
        var id: String { rawValue }
        var title: String {
            switch self {
            case .answer: "Answer this"
            case .summary: "Summarize"
            case .reply: "What to say"
            case .questions: "Questions to ask"
            case .actions: "Action items"
            }
        }
        var symbol: String {
            switch self {
            case .answer: "sparkles"
            case .summary: "text.alignleft"
            case .reply: "text.bubble"
            case .questions: "questionmark.bubble"
            case .actions: "checklist"
            }
        }
    }

    // MARK: State

    @Published private(set) var isRunning = false
    @Published private(set) var startedAt: Date?
    @Published var title = ""
    @Published private(set) var lines: [Line] = []
    @Published private(set) var partial: [Speaker: String] = [:]
    @Published private(set) var cards: [Card] = []
    @Published private(set) var highlights: [Line] = []
    @Published var myNotes = ""
    @Published private(set) var brief: String?
    @Published private(set) var status: String?
    @Published private(set) var isSaving = false
    @Published private(set) var lastSaved: SavedMeeting?
    @Published private(set) var recent: [SavedMeeting] = []
    /// The answer showing in the closed notch, while it's fresh.
    @Published private(set) var notchCard: Card?
    @Published var askText = ""
    @Published private(set) var askAnswer: String?
    @Published private(set) var isAsking = false

    private let settings: SettingsStore
    private let calendar: CalendarService
    private var mic: MicCapture?
    private var system: SystemCapture?
    private var transcribers: [Speaker: LiveTranscriber] = [:]
    private var answering = false
    private var pendingQuestion: String?
    private var notchTask: Task<Void, Never>?
    private var watchTimer: Timer?
    private var autoStarted = false
    private var quietSince: Date?
    private var attendees: [String] = []

    init(settings: SettingsStore, calendar: CalendarService) {
        self.settings = settings
        self.calendar = calendar
    }

    func start() {
        Self.prepareFolders()
        refreshRecent()
        watchTimer?.invalidate()
        watchTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchCalls() }
        }
    }

    // MARK: Starting and stopping

    func begin(auto: Bool = false) {
        guard !isRunning else { return }
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard status == .authorized else {
                    self.status = "Allow Speech Recognition for MacIsland in System Settings › Privacy & Security"
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    Task { @MainActor in
                        guard granted else {
                            self.status = "Allow the microphone for MacIsland in System Settings › Privacy & Security"
                            return
                        }
                        self.startCapture(auto: auto)
                    }
                }
            }
        }
    }

    private func startCapture(auto: Bool) {
        guard !isRunning else { return }
        lines = []; partial = [:]; cards = []; highlights = []; myNotes = ""
        brief = nil; status = nil; lastSaved = nil; notchCard = nil
        autoStarted = auto
        let event = currentEvent()
        title = event?.title ?? "Meeting \(Date().formatted(date: .abbreviated, time: .shortened))"
        attendees = event.map { calendar.attendeeNames(for: $0.id) } ?? []

        for speaker in [Speaker.you, .them] {
            let transcriber = LiveTranscriber()
            transcriber.onPartial = { [weak self] text in self?.partial[speaker] = text }
            transcriber.onCommit = { [weak self] text in self?.commit(text, from: speaker) }
            transcribers[speaker] = transcriber
        }
        guard transcribers.values.allSatisfy({ $0.start() }) else {
            status = "Speech recognition isn't ready on this Mac. Check System Settings › Keyboard › Dictation."
            stopCapture()
            return
        }
        let you = transcribers[.you]!, them = transcribers[.them]!
        mic = MicCapture { buffer in you.append(buffer) }
        system = SystemCapture { buffer in them.append(buffer) }
        if mic?.start() != true { status = "Couldn't open the microphone" }
        if system?.start() != true { status = "Couldn't capture the call's audio. Allow System Audio Recording for MacIsland in Privacy & Security." }

        isRunning = true
        startedAt = Date()
        makeBrief()
    }

    /// Stops listening and writes the notes.
    func end() {
        guard isRunning else { return }
        for (speaker, transcriber) in transcribers {
            if let text = transcriber.flush() { commit(text, from: speaker) }
        }
        stopCapture()
        isRunning = false
        Task { await save() }
    }

    private func stopCapture() {
        mic?.stop(); system?.stop()
        mic = nil; system = nil
        transcribers.values.forEach { $0.stop() }
        transcribers = [:]
        partial = [:]
    }

    /// Starts by itself when a call app opens the microphone, if that's turned on, and stops a
    /// little after the call ends.
    private func watchCalls() {
        let inCall = ActivityCenter.microphoneApps().contains { bundle in
            bundle != Bundle.main.bundleIdentifier && (ActivityCenter.callApps[bundle] != nil || ActivityCenter.browsers.contains(bundle))
                && !["com.granola.app", "com.openai.chat", "com.anthropic.claudefordesktop", "com.apple.VoiceMemos"].contains(bundle)
        }
        if inCall {
            quietSince = nil
            if !isRunning, settings.meetingAutoStart { begin(auto: true) }
        } else if isRunning, autoStarted {
            if quietSince == nil { quietSince = Date() }
            if let quietSince, Date().timeIntervalSince(quietSince) > 25 { end() }
        }
    }

    // MARK: Transcript

    private func commit(_ text: String, from speaker: Speaker) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partial[speaker] = nil
        guard clean.count > 1 else { return }
        lines.append(Line(speaker: speaker, text: clean, at: Date()))
        if speaker == .them, settings.meetingAutoAnswer, Self.isQuestion(clean) {
            answer(clean)
        }
    }

    /// A question from the other side: a question mark, or a sentence that opens like one.
    static func isQuestion(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.hasSuffix("?") { return true }
        guard lower.split(separator: " ").count >= 4 else { return false }
        let openers = ["what", "how", "why", "when", "where", "who", "which", "can you", "could you", "would you",
                       "do you", "does", "did you", "is it", "is there", "are you", "are there", "will you", "will it",
                       "have you", "should", "any idea", "tell me", "walk me through", "explain"]
        return openers.contains { lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ",") }
    }

    /// Saves the last thing said, or what's being said now, as a highlight.
    func highlight() {
        if let line = lines.last { highlights.append(line) }
    }

    var consentMessage: String {
        "Quick heads-up: I'm using an AI notetaker on my Mac to transcribe this call so I can focus on the conversation. Happy to turn it off if you'd prefer."
    }

    func copyConsent() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(consentMessage, forType: .string)
    }

    // MARK: Live help

    /// Answers the client's question as you'd say it, from your knowledge pack and past meetings.
    func answer(_ question: String? = nil) {
        let question = question ?? lastQuestion() ?? lines.last(where: { $0.speaker == .them })?.text
        guard let question else { status = "Nothing to answer yet"; return }
        guard !answering else { pendingQuestion = question; return }
        answering = true
        let system = """
        You are a live meeting copilot for \(NSFullUserName()). The other person in the call just asked a question. \
        Write what \(NSFullUserName()) can say back, in first person, in one to three short spoken sentences. \
        Use the knowledge pack and past meetings below as the source of truth. If they don't cover it, give an honest, \
        safe answer and add "(confirm)" for anything uncertain. No preamble, no quotes, no bullet points.

        KNOWLEDGE PACK:
        \(Self.knowledge())

        PAST MEETINGS WITH THESE PEOPLE:
        \(brief ?? "None found.")
        """
        let prompt = "RECENT TRANSCRIPT:\n\(recentTranscript(80))\n\nQUESTION TO ANSWER:\n\(question)"
        run(kind: .answer, title: question, system: system, prompt: prompt, model: ClaudeClient.quickModel, showInNotch: true) { [weak self] in
            guard let self else { return }
            self.answering = false
            if let next = self.pendingQuestion {
                self.pendingQuestion = nil
                self.answer(next)
            }
        }
    }

    func run(_ prompt: QuickPrompt) {
        if prompt == .answer { answer(); return }
        let ask: String
        switch prompt {
        case .answer: return
        case .summary: ask = "Summarize the meeting so far in four short bullet points."
        case .reply: ask = "Suggest what \(NSFullUserName()) should say next, in two or three sentences, to move the conversation forward."
        case .questions: ask = "Suggest three sharp questions \(NSFullUserName()) should ask next, one line each."
        case .actions: ask = "List the action items so far, one line each, with who owns each."
        }
        let system = """
        You help \(NSFullUserName()) during a live meeting. Be brief and concrete; this is read mid-conversation. \
        Use the knowledge pack where it helps.

        KNOWLEDGE PACK:
        \(Self.knowledge())
        """
        run(kind: .prompt, title: prompt.title, system: system, prompt: "TRANSCRIPT SO FAR:\n\(recentTranscript(250))\n\nMY NOTES:\n\(myNotes)\n\nTASK: \(ask)", model: ClaudeClient.quickModel, showInNotch: false, done: nil)
    }

    private func run(kind: Card.Kind, title: String, system: String, prompt: String, model: String, showInNotch: Bool, done: (() -> Void)?) {
        guard ClaudeClient.hasKey else {
            status = ClaudeClient.Failure.noKey.errorDescription
            done?()
            return
        }
        let card = Card(kind: kind, title: title, text: "", isLoading: true, at: Date())
        cards.insert(card, at: 0)
        if showInNotch { showInNotchCard(card) }
        Task { @MainActor [weak self] in
            do {
                let reply = try await ClaudeClient.ask(system: system, prompt: prompt, model: model, maxTokens: 400) { text in
                    self?.update(card.id, text: text, loading: true)
                }
                self?.update(card.id, text: reply, loading: false)
            } catch {
                self?.update(card.id, text: error.localizedDescription, loading: false)
            }
            done?()
        }
    }

    private func update(_ id: UUID, text: String, loading: Bool) {
        if let index = cards.firstIndex(where: { $0.id == id }) {
            cards[index].text = text
            cards[index].isLoading = loading
        }
        if notchCard?.id == id {
            notchCard?.text = text
            notchCard?.isLoading = loading
            if !loading { scheduleNotchHide(after: 16) }
        }
    }

    private func showInNotchCard(_ card: Card) {
        notchCard = card
        scheduleNotchHide(after: 30)
    }

    private func scheduleNotchHide(after seconds: Double) {
        notchTask?.cancel()
        notchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notchCard = nil
        }
    }

    func dismissNotchCard() {
        notchTask?.cancel()
        notchCard = nil
    }

    func copy(_ card: Card) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(card.text, forType: .string)
    }

    private func lastQuestion() -> String? {
        lines.reversed().prefix(8).first { $0.speaker == .them && Self.isQuestion($0.text) }?.text
    }

    private func recentTranscript(_ count: Int) -> String {
        lines.suffix(count).map { "\($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
    }

    // MARK: Brief and memory

    /// Before the meeting: what happened last time with the same people.
    private func makeBrief() {
        let related = Self.relatedMeetings(title: title, attendees: attendees)
        guard !related.isEmpty else { return }
        let past = related.prefix(3).map { meeting -> String in
            let text = (try? String(contentsOf: meeting.url, encoding: .utf8)) ?? ""
            return "### \(meeting.title) (\(meeting.date.formatted(date: .abbreviated, time: .omitted)))\n\(Self.notesSection(of: text).prefix(4000))"
        }.joined(separator: "\n\n")
        brief = past
        guard ClaudeClient.hasKey else { return }
        let system = "Write a pre-meeting brief in at most five short bullet points: what was discussed last time, what was promised and by whom, open questions, and what to watch for now. Plain text bullets starting with •."
        Task { @MainActor [weak self] in
            if let text = try? await ClaudeClient.ask(system: system, prompt: past, model: ClaudeClient.carefulModel, maxTokens: 350) {
                self?.brief = text
            }
        }
    }

    /// Answers a question across every saved meeting, like "what did I promise this week?".
    func askMeetings() {
        let question = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard ClaudeClient.hasKey else { askAnswer = ClaudeClient.Failure.noKey.errorDescription; return }
        isAsking = true
        askAnswer = ""
        var corpus = ""
        for meeting in Self.savedMeetings() {
            guard corpus.count < 160_000, let text = try? String(contentsOf: meeting.url, encoding: .utf8) else { continue }
            corpus += "\n\n=== \(meeting.title) — \(meeting.date.formatted(date: .abbreviated, time: .shortened)) ===\n" + text.prefix(12_000)
        }
        let system = "You answer questions about the person's own past meetings, from their saved notes and transcripts below. Be specific, name the meeting and date you got each fact from, and say plainly if the notes don't say.\n\nMEETINGS:\(corpus.isEmpty ? " none saved yet." : corpus)"
        Task { @MainActor [weak self] in
            do {
                let reply = try await ClaudeClient.ask(system: system, prompt: question, model: ClaudeClient.carefulModel, maxTokens: 700) { text in
                    self?.askAnswer = text
                }
                self?.askAnswer = reply
            } catch {
                self?.askAnswer = error.localizedDescription
            }
            self?.isAsking = false
        }
    }

    // MARK: Saving

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let started = startedAt ?? Date()
        let minutes = max(1, Int(Date().timeIntervalSince(started) / 60))
        let transcript = lines.map { "**\($0.speaker.rawValue)** (\($0.at.formatted(date: .omitted, time: .shortened))): \($0.text)" }.joined(separator: "\n\n")

        var notes = ""
        if ClaudeClient.hasKey, !lines.isEmpty {
            let system = """
            Turn this meeting into notes for \(NSFullUserName()). Their own notes come first and matter most: keep their points \
            and fill them in from the transcript. Markdown with exactly these sections: ## Summary (three to five bullets), \
            ## Decisions, ## Action items (as "- [ ] Owner: task"), ## Open questions, ## Follow-up email (a short, warm email \
            \(NSFullUserName()) can send). Leave a section with "None" if empty. Use only what was said.
            """
            let prompt = "TITLE: \(title)\nATTENDEES: \(attendees.joined(separator: ", "))\n\nMY NOTES:\n\(myNotes.isEmpty ? "(none)" : myNotes)\n\nHIGHLIGHTS:\n\(highlights.map { "- \($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n"))\n\nTRANSCRIPT:\n\(recentTranscript(4000))"
            notes = (try? await ClaudeClient.ask(system: system, prompt: prompt, model: ClaudeClient.carefulModel, maxTokens: 2000)) ?? ""
        }

        var file = """
        ---
        title: \(title.replacingOccurrences(of: "\n", with: " "))
        date: \(ISO8601DateFormatter().string(from: started))
        duration: \(minutes) min
        attendees: \(attendees.joined(separator: ", "))
        ---

        # \(title)

        """
        file += notes.isEmpty ? "## Notes\n\n\(ClaudeClient.hasKey ? "Nothing was said." : "Add your Anthropic API key in Settings › Meetings to get notes written for you.")\n" : notes + "\n"
        if !myNotes.isEmpty { file += "\n## My notes\n\n\(myNotes)\n" }
        if !highlights.isEmpty { file += "\n## Highlights\n\n" + highlights.map { "- **\($0.speaker.rawValue):** \($0.text)" }.joined(separator: "\n") + "\n" }
        let answers = cards.filter { $0.kind == .answer && !$0.isLoading }
        if !answers.isEmpty { file += "\n## Answers suggested\n\n" + answers.reversed().map { "- **Q:** \($0.title)\n  **A:** \($0.text)" }.joined(separator: "\n") + "\n" }
        file += "\n## Transcript\n\n\(transcript.isEmpty ? "(empty)" : transcript)\n"

        let name = "\(Self.fileDate.string(from: started)) \(Self.safe(title)).md"
        let url = Self.meetingsFolder.appendingPathComponent(name)
        do {
            try file.write(to: url, atomically: true, encoding: .utf8)
            lastSaved = SavedMeeting(url: url, title: title, date: started)
        } catch {
            status = "Couldn't save the notes: \(error.localizedDescription)"
        }
        refreshRecent()
    }

    func refreshRecent() {
        recent = Array(Self.savedMeetings().prefix(12))
    }

    func open(_ meeting: SavedMeeting) { NSWorkspace.shared.open(meeting.url) }
    func openMeetingsFolder() { Self.prepareFolders(); NSWorkspace.shared.open(Self.meetingsFolder) }
    func openKnowledgeFolder() { Self.prepareFolders(); NSWorkspace.shared.open(Self.knowledgeFolder) }

    private func currentEvent() -> UpcomingEvent? {
        let now = Date()
        return calendar.agenda.first { !$0.isAllDay && $0.start.addingTimeInterval(-10 * 60) <= now && $0.end >= now }
    }

    // MARK: Files

    static var meetingsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacIsland/Meetings", isDirectory: true)
    }

    static var knowledgeFolder: URL { meetingsFolder.appendingPathComponent("Knowledge", isDirectory: true) }

    static func prepareFolders() {
        try? FileManager.default.createDirectory(at: knowledgeFolder, withIntermediateDirectories: true)
        let readme = knowledgeFolder.appendingPathComponent("About me.md")
        guard !FileManager.default.fileExists(atPath: readme.path) else { return }
        let template = """
        # About me and my work

        Everything in this folder (.md and .txt files) is what the meeting copilot answers from.
        Replace this with your own details, or add more files: services, pricing, process, case studies, FAQs.

        ## Who I am
        - Name, role, company

        ## What we offer
        - Service: what it includes, typical timeline, starting price

        ## How we work
        - Process, communication, payment terms

        ## Proof
        - Clients, results, awards

        ## Common questions
        - Q: … A: …
        """
        try? template.write(to: readme, atomically: true, encoding: .utf8)
    }

    /// The knowledge pack: every .md and .txt in the Knowledge folder, up to about 40,000 characters.
    static func knowledge() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: knowledgeFolder, includingPropertiesForKeys: nil)) ?? []
        var text = ""
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where ["md", "txt"].contains(file.pathExtension.lowercased()) {
            guard let body = try? String(contentsOf: file, encoding: .utf8), text.count < 40_000 else { continue }
            text += "\n--- \(file.deletingPathExtension().lastPathComponent) ---\n" + body.prefix(40_000 - text.count)
        }
        return text.isEmpty ? "None yet." : text
    }

    static func savedMeetings() -> [SavedMeeting] {
        let files = (try? FileManager.default.contentsOfDirectory(at: meetingsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "md" }.compactMap { url -> SavedMeeting? in
            let name = url.deletingPathExtension().lastPathComponent
            let date = fileDate.date(from: String(name.prefix(15))) ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let title = name.count > 16 ? String(name.dropFirst(16)) : name
            return SavedMeeting(url: url, title: title, date: date)
        }
        .sorted { $0.date > $1.date }
    }

    /// Earlier meetings with any of the same attendees, or a title sharing a meaningful word.
    static func relatedMeetings(title: String, attendees: [String]) -> [SavedMeeting] {
        let words = Set(title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 3 && !["meeting", "call", "sync", "with", "weekly"].contains($0) })
        let people = attendees.map { $0.lowercased() }.filter { $0.count > 2 }
        return savedMeetings().filter { meeting in
            guard let text = try? String(contentsOf: meeting.url, encoding: .utf8) else { return false }
            let head = text.prefix(600).lowercased()
            if people.contains(where: { head.contains($0) }) { return true }
            let titleWords = Set(meeting.title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            return !words.isDisjoint(with: titleWords)
        }
    }

    static func notesSection(of text: String) -> String {
        guard let range = text.range(of: "## Transcript") else { return text }
        return String(text[..<range.lowerBound])
    }

    static let fileDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter
    }()

    static func safe(_ title: String) -> String {
        let allowed = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" ? Character($0) : " " }
        return String(String(allowed).split(separator: " ").joined(separator: " ").prefix(60))
    }
}

// MARK: - Transcription

/// One stream of speech to text, on this Mac. Each utterance becomes its own short request, ended
/// by a pause, which keeps recognition fresh over a long meeting and marks where questions end.
@MainActor
final class LiveTranscriber {
    var onPartial: ((String) -> Void)?
    var onCommit: ((String) -> Void)?

    private let feed = RequestFeed()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var text = ""
    private var lastChange = Date()
    private var requestStarted = Date()
    private var timer: Timer?

    func start() -> Bool {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer, recognizer.isAvailable else { return false }
        self.recognizer = recognizer
        newRequest()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        return true
    }

    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        feed.append(buffer)
    }

    /// Ends the current utterance now and returns it, if anything was said.
    func flush() -> String? {
        let said = text.trimmingCharacters(in: .whitespaces)
        text = ""
        return said.isEmpty ? nil : said
    }

    func stop() {
        timer?.invalidate(); timer = nil
        task?.cancel(); task = nil
        feed.set(nil)
    }

    private func newRequest() {
        guard let recognizer else { return }
        task?.cancel()
        generation += 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        request.taskHint = .dictation
        feed.set(request)
        text = ""
        requestStarted = Date()
        lastChange = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let said = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                if let said, said != self.text {
                    self.text = said
                    self.lastChange = Date()
                    self.onPartial?(said)
                }
                if final || error != nil { self.commitAndRestart() }
            }
        }
    }

    private func tick() {
        let now = Date()
        let paused = !text.isEmpty && now.timeIntervalSince(lastChange) > 1.3
        let long = now.timeIntervalSince(requestStarted) > 50
        if paused || long { commitAndRestart() }
    }

    private func commitAndRestart() {
        if let said = flush() { onCommit?(said) }
        feed.current?.endAudio()
        newRequest()
    }
}

/// Hands audio from the capture threads to whichever recognition request is current.
final class RequestFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    var current: SFSpeechAudioBufferRecognitionRequest? {
        lock.lock(); defer { lock.unlock() }
        return request
    }

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); self.request = request; lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let request = self.request; lock.unlock()
        request?.append(buffer)
    }
}

// MARK: - Audio

/// Your side: the microphone, with the system's echo cancellation so the call's audio coming out
/// of the speakers isn't heard as you.
final class MicCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let onBuffer: (AVAudioPCMBuffer) -> Void

    init(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    func start() -> Bool {
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return false }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [onBuffer] buffer, _ in onBuffer(buffer) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); return false }
        return true
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Their side: everything the Mac plays, from a Core Audio process tap (no bot, no recording kept).
final class SystemCapture: @unchecked Sendable {
    private let onBuffer: (AVAudioPCMBuffer) -> Void
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private let queue = DispatchQueue(label: "app.macisland.meeting-audio", qos: .userInitiated)

    init(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    func start() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return false }

        var streamFormat = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &streamFormat) == noErr,
              let format = AVAudioFormat(streamDescription: &streamFormat) else { stop(); return false }
        self.format = format

        guard let outputUID = Self.defaultOutputUID() else { stop(); return false }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MacIsland Meeting",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr else { stop(); return false }
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
            self?.forward(input)
        }
        guard status == noErr, let procID, AudioDeviceStart(aggregateID, procID) == noErr else { stop(); return false }
        return true
    }

    private func forward(_ input: UnsafePointer<AudioBufferList>) {
        guard let format else { return }
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = source.first, first.mDataByteSize > 0 else { return }
        let bytesPerFrame = max(1, Int(format.streamDescription.pointee.mBytesPerFrame))
        let frames = AVAudioFrameCount(Int(first.mDataByteSize) / bytesPerFrame)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        let destination = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        for index in 0..<min(source.count, destination.count) {
            guard let from = source[index].mData, let to = destination[index].mData else { continue }
            memcpy(to, from, Int(min(source[index].mDataByteSize, destination[index].mDataByteSize)))
        }
        onBuffer(buffer)
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}
