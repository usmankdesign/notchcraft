import AppKit
import Combine

// MARK: - Pomodoro

/// A Pomodoro timer: focus, short break, and a long break after every fourth session.
/// It can run a Shortcut when a focus session starts and ends, which is how you switch a Focus mode on and off.
@MainActor
final class FocusTimer: ObservableObject {
    enum Phase: String {
        case focus, shortBreak, longBreak

        var title: String {
            switch self {
            case .focus: "Focus"
            case .shortBreak: "Short break"
            case .longBreak: "Long break"
            }
        }
    }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var isRunning = false
    @Published private(set) var pausedRemaining: TimeInterval?
    @Published private(set) var tick = Date()
    @Published private(set) var lastFinishedAt: Date?
    @Published private(set) var sessionsToday = 0

    var onFinish: ((Phase) -> Void)?

    private let settings: SettingsStore
    private var endDate: Date?
    private var timer: Timer?
    private var sessionsDay = Calendar.current.startOfDay(for: Date())

    init(settings: SettingsStore) {
        self.settings = settings
    }

    var total: TimeInterval {
        let minutes: Int
        switch phase {
        case .focus: minutes = settings.focusMinutes
        case .shortBreak: minutes = settings.shortBreakMinutes
        case .longBreak: minutes = settings.longBreakMinutes
        }
        return TimeInterval(max(1, minutes) * 60)
    }

    var remaining: TimeInterval {
        if isRunning, let endDate { return max(0, endDate.timeIntervalSince(tick)) }
        return pausedRemaining ?? total
    }

    var progress: Double {
        total > 0 ? min(1, max(0, 1 - remaining / total)) : 0
    }

    var isPaused: Bool { !isRunning && pausedRemaining != nil }
    var isActive: Bool { isRunning || isPaused }

    var finishedRecently: Bool {
        guard let lastFinishedAt else { return false }
        return Date().timeIntervalSince(lastFinishedAt) < 90
    }

    func start() {
        guard !isRunning else { return }
        let resuming = pausedRemaining != nil
        endDate = Date().addingTimeInterval(remaining)
        pausedRemaining = nil
        isRunning = true
        tick = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        if !resuming && phase == .focus { ShortcutsRunner.run(settings.focusStartShortcut) }
    }

    func pause() {
        guard isRunning else { return }
        pausedRemaining = remaining
        stopTimer()
    }

    func toggle() {
        isRunning ? pause() : start()
    }

    func reset() {
        let wasFocusing = isActive && phase == .focus
        stopTimer()
        pausedRemaining = nil
        phase = .focus
        if wasFocusing { ShortcutsRunner.run(settings.focusEndShortcut) }
    }

    func skip() {
        let wasRunning = isRunning
        stopTimer()
        pausedRemaining = nil
        advance(completed: false)
        if wasRunning { start() }
    }

    /// Picks which phase runs next, when nothing is running.
    func select(_ phase: Phase) {
        guard !isRunning else { return }
        pausedRemaining = nil
        self.phase = phase
    }

    func adjust(byMinutes minutes: Int) {
        guard !isActive, phase == .focus else { return }
        settings.focusMinutes = min(180, max(5, settings.focusMinutes + minutes))
    }

    private func step() {
        tick = Date()
        if remaining <= 0 { finish() }
    }

    private func finish() {
        stopTimer()
        pausedRemaining = nil
        let finished = phase
        if finished == .focus {
            let today = Calendar.current.startOfDay(for: Date())
            if today != sessionsDay {
                sessionsDay = today
                sessionsToday = 0
            }
            sessionsToday += 1
            ShortcutsRunner.run(settings.focusEndShortcut)
        }
        lastFinishedAt = Date()
        NSSound(named: finished == .focus ? "Glass" : "Hero")?.play()
        advance(completed: true)
        onFinish?(finished)
        if settings.pomodoroAutoAdvance { start() }
    }

    private func advance(completed: Bool) {
        switch phase {
        case .focus:
            let every = max(2, settings.longBreakEvery)
            phase = (completed && sessionsToday > 0 && sessionsToday % every == 0) ? .longBreak : .shortBreak
        case .shortBreak, .longBreak:
            phase = .focus
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        endDate = nil
        isRunning = false
    }
}

// MARK: - Quick timers

/// Any number of simple countdowns running side by side, like the Clock app's timers.
@MainActor
final class QuickTimers: ObservableObject {
    struct Countdown: Identifiable, Equatable {
        let id = UUID()
        let label: String
        let duration: TimeInterval
        var endDate: Date?
        var pausedRemaining: TimeInterval?

        func remaining(at date: Date) -> TimeInterval {
            if let endDate { return max(0, endDate.timeIntervalSince(date)) }
            return pausedRemaining ?? duration
        }

        var isRunning: Bool { endDate != nil }
    }

    static let presets: [Int] = [1, 3, 5, 10, 15, 25, 45, 60]

    @Published private(set) var timers: [Countdown] = []
    @Published private(set) var tick = Date()

    var onFinish: ((Countdown) -> Void)?
    private var timer: Timer?

    var nextToFinish: Countdown? {
        timers.filter(\.isRunning).min { $0.remaining(at: tick) < $1.remaining(at: tick) }
    }

    func add(minutes: Int, label: String? = nil) {
        let seconds = TimeInterval(max(1, minutes) * 60)
        let name = label ?? (minutes >= 60 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min")
        timers.append(Countdown(label: name, duration: seconds, endDate: Date().addingTimeInterval(seconds)))
        ensureTicking()
    }

    func toggle(_ countdown: Countdown) {
        guard let index = timers.firstIndex(where: { $0.id == countdown.id }) else { return }
        if let end = timers[index].endDate {
            timers[index].pausedRemaining = max(0, end.timeIntervalSinceNow)
            timers[index].endDate = nil
        } else {
            let remaining = timers[index].pausedRemaining ?? timers[index].duration
            timers[index].endDate = Date().addingTimeInterval(remaining)
            timers[index].pausedRemaining = nil
            ensureTicking()
        }
    }

    func cancel(_ countdown: Countdown) {
        timers.removeAll { $0.id == countdown.id }
        stopIfIdle()
    }

    private func ensureTicking() {
        tick = Date()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    private func step() {
        tick = Date()
        let done = timers.filter { $0.isRunning && $0.remaining(at: tick) <= 0 }
        guard !done.isEmpty else { return }
        timers.removeAll { item in done.contains { $0.id == item.id } }
        for countdown in done {
            NSSound(named: "Ping")?.play()
            onFinish?(countdown)
        }
        stopIfIdle()
    }

    private func stopIfIdle() {
        if !timers.contains(where: \.isRunning) {
            timer?.invalidate()
            timer = nil
        }
    }
}

// MARK: - Clipboard history

/// Recent text you copied, kept in memory only. Items that password managers mark as
/// concealed or transient are never recorded.
@MainActor
final class ClipboardHistory: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let date: Date
        let appName: String?
        var isPinned = false
    }

    @Published private(set) var entries: [Entry] = []
    @Published var query = ""

    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private let limit = 50

    private static let ignoredTypes: Set<NSPasteboard.PasteboardType> = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
        NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"),
        NSPasteboard.PasteboardType("com.agilebits.onepassword")
    ]

    var filtered: [Entry] {
        let sorted = entries.filter(\.isPinned) + entries.filter { !$0.isPinned }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { $0.text.localizedCaseInsensitiveContains(trimmed) }
    }

    /// Called with each new copy, for the optional peek in the notch.
    var onCopy: ((String) -> Void)?

    func setEnabled(_ enabled: Bool) {
        timer?.invalidate()
        timer = nil
        guard enabled else {
            entries.removeAll()
            return
        }
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        if let types = pasteboard.types, !Self.ignoredTypes.isDisjoint(with: types) { return }
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let wasPinned = entries.first(where: { $0.text == text })?.isPinned ?? false
        entries.removeAll { $0.text == text }
        entries.insert(Entry(text: text, date: Date(), appName: NSWorkspace.shared.frontmostApplication?.localizedName, isPinned: wasPinned), at: 0)
        onCopy?(text)
        let unpinned = entries.filter { !$0.isPinned }
        if unpinned.count > limit, let oldest = unpinned.last {
            entries.removeAll { $0.id == oldest.id }
        }
    }

    func copy(_ entry: Entry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(entry.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }

    func togglePin(_ entry: Entry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].isPinned.toggle()
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
    }

    func clear() {
        entries.removeAll { !$0.isPinned }
    }
}
