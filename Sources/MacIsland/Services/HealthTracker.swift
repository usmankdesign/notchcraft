import AppKit
import Combine
import CoreGraphics
import Foundation

/// Time at the Mac, breaks, water and mindful minutes, worked out on this Mac from keyboard and
/// trackpad activity. Nothing is read from or written to Apple Health, and nothing leaves the Mac.
@MainActor
final class HealthTracker: ObservableObject {
    struct Day: Codable, Equatable {
        var active: TimeInterval = 0
        var longestSit: TimeInterval = 0
        var breaks = 0
        var water = 0
        var mindful = 0
    }

    enum Exercise: String, CaseIterable, Identifiable {
        case move, breathe, stretch, eyes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .move: "Move"
            case .breathe: "Breathe"
            case .stretch: "Stretch"
            case .eyes: "Eye rest"
            }
        }
        var detail: String {
            switch self {
            case .move: "3 min"
            case .breathe: "4-4-4-4"
            case .stretch: "Full desk"
            case .eyes: "20 s"
            }
        }
        var symbol: String {
            switch self {
            case .move: "figure.walk"
            case .breathe: "wind"
            case .stretch: "figure.flexibility"
            case .eyes: "eye.fill"
            }
        }
        var seconds: TimeInterval {
            switch self {
            case .move: 180
            case .breathe: 64
            case .stretch: 90
            case .eyes: 20
            }
        }
        var steps: [String] {
            switch self {
            case .move: ["Stand up and walk around", "Refill your water", "Roll your shoulders back", "Walk a little more"]
            case .breathe: ["Breathe in", "Hold", "Breathe out", "Hold"]
            case .stretch: ["Reach both arms up", "Lean left, then right", "Turn your head slowly side to side", "Stretch your wrists and fingers", "Roll your shoulders"]
            case .eyes: ["Look at something 6 metres away"]
            }
        }
    }

    @Published private(set) var today = Day()
    @Published private(set) var currentSit: TimeInterval = 0
    @Published private(set) var exercise: Exercise?
    @Published private(set) var exerciseEnds: Date?
    @Published private(set) var tick = Date()
    /// The last seven days, oldest first, for the week's dots.
    @Published private(set) var week: [(date: Date, day: Day)] = []

    var onNotice: ((String, String?, String) -> Void)?

    private let settings: SettingsStore
    private var timer: Timer?
    private var exerciseTimer: Timer?
    private var inBreak = false
    private var remindedThisSit = false
    private var dayKey = HealthTracker.key(for: Date())
    static let step: TimeInterval = 15
    /// Five minutes away from the keyboard and trackpad counts as a break.
    static let breakAfter: TimeInterval = 300

    init(settings: SettingsStore) {
        self.settings = settings
        today = Self.load(dayKey)
        refreshWeek()
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: Self.step, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Water and exercises

    func addWater(_ delta: Int = 1) {
        today.water = max(0, today.water + delta)
        save()
    }

    func begin(_ exercise: Exercise) {
        self.exercise = exercise
        exerciseEnds = Date().addingTimeInterval(exercise.seconds)
        tick = Date()
        exerciseTimer?.invalidate()
        exerciseTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceExercise() }
        }
    }

    func endExercise(completed: Bool = false) {
        exerciseTimer?.invalidate()
        exerciseTimer = nil
        if completed, let exercise {
            today.breaks += 1
            if exercise == .breathe { today.mindful += 1 }
            if today.longestSit < currentSit { today.longestSit = currentSit }
            currentSit = 0
            remindedThisSit = false
            NSSound(named: "Glass")?.play()
            save()
        }
        exercise = nil
        exerciseEnds = nil
    }

    var exerciseRemaining: TimeInterval {
        guard let exerciseEnds else { return 0 }
        return max(0, exerciseEnds.timeIntervalSince(tick))
    }

    var exerciseProgress: Double {
        guard let exercise else { return 0 }
        return min(1, max(0, 1 - exerciseRemaining / exercise.seconds))
    }

    /// The instruction for this moment: box breathing changes every four seconds, the others every few.
    var exerciseStep: String {
        guard let exercise else { return "" }
        let elapsed = exercise.seconds - exerciseRemaining
        let steps = exercise.steps
        let each = exercise == .breathe ? 4 : max(1, exercise.seconds / Double(steps.count))
        return steps[min(steps.count - 1, Int(elapsed / each) % steps.count)]
    }

    private func advanceExercise() {
        tick = Date()
        if exerciseRemaining <= 0 { endExercise(completed: true) }
    }

    // MARK: Sampling

    private func sample() {
        rollDayIfNeeded()
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if idle < 60 {
            today.active += Self.step
            currentSit += Self.step
            inBreak = false
            if today.longestSit < currentSit { today.longestSit = currentSit }
            remindIfNeeded()
        } else if idle >= Self.breakAfter, !inBreak {
            inBreak = true
            if currentSit >= 600 { today.breaks += 1 }
            currentSit = 0
            remindedThisSit = false
        }
        save()
    }

    private func remindIfNeeded() {
        guard settings.breakReminders, !remindedThisSit, exercise == nil else { return }
        let limit = TimeInterval(settings.breakEveryMinutes * 60)
        guard currentSit >= limit else { return }
        remindedThisSit = true
        onNotice?("Time for a break", "\(Int(currentSit / 60)) min at your Mac. Stand up and move for a few minutes.", "figure.walk")
    }

    private func rollDayIfNeeded() {
        let key = Self.key(for: Date())
        guard key != dayKey else { return }
        save()
        dayKey = key
        today = Self.load(key)
        currentSit = 0
        refreshWeek()
    }

    // MARK: Storage

    private func save() {
        if let data = try? JSONEncoder().encode(today) {
            UserDefaults.standard.set(data, forKey: "health.day." + dayKey)
        }
        if let last = week.last, Self.key(for: last.date) == dayKey {
            week[week.count - 1] = (last.date, today)
        }
    }

    private func refreshWeek() {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        week = (0..<7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: start) else { return nil }
            let key = Self.key(for: date)
            return (date, key == dayKey ? today : Self.load(key))
        }
        // Keep two weeks of days, no more.
        if let cutoff = calendar.date(byAdding: .day, value: -14, to: start) {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("health.day.") {
                let stamp = String(key.dropFirst("health.day.".count))
                if let date = Self.formatter.date(from: stamp), date < cutoff { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
    }

    /// A good day: some water and at least one real break for every two hours at the Mac.
    func metGoals(_ day: Day) -> Bool {
        day.active > 1800 && day.water >= max(1, settings.waterGoal / 2) && day.breaks >= max(1, Int(day.active / 7200))
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static func key(for date: Date) -> String { formatter.string(from: date) }

    private static func load(_ key: String) -> Day {
        guard let data = UserDefaults.standard.data(forKey: "health.day." + key),
              let day = try? JSONDecoder().decode(Day.self, from: data) else { return Day() }
        return day
    }
}
