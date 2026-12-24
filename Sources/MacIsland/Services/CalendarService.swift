import Combine
import AppKit
import EventKit

struct UpcomingEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let location: String?
    let color: NSColor
    let meetingURL: URL?
    let provider: String?
    var isAllDay = false

    static func == (lhs: UpcomingEvent, rhs: UpcomingEvent) -> Bool {
        lhs.id == rhs.id && lhs.start == rhs.start && lhs.end == rhs.end && lhs.title == rhs.title
    }
}

/// The next few events from the calendars on this Mac, with one-click join links.
@MainActor
final class CalendarService: ObservableObject {
    @Published private(set) var events: [UpcomingEvent] = []
    /// Today and the next two weeks, all-day events included, for the Calendar panel's agenda.
    @Published private(set) var agenda: [UpcomingEvent] = []
    /// The days, as start-of-day dates, that have at least one event in the months around now,
    /// for the dots under the month grid.
    @Published private(set) var busyDays: Set<Date> = []
    @Published private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var now = Date()

    private let store = EKEventStore()

    /// The names (or addresses) of an event's invitees, for the meeting copilot's memory of who was there.
    func attendeeNames(for id: String) -> [String] {
        guard let event = store.event(withIdentifier: id) else { return [] }
        return (event.attendees ?? []).compactMap { attendee in
            if let name = attendee.name, !name.isEmpty { return name }
            let address = attendee.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
            return address.isEmpty ? nil : address
        }
    }
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    var hasAccess: Bool { status == .fullAccess }

    /// Whole minutes until the next event that hasn't started yet.
    var minutesUntilNextEvent: Int? {
        guard let next = events.first(where: { $0.start > now }) else { return nil }
        return Int((next.start.timeIntervalSince(now) / 60).rounded(.up))
    }

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func requestAccess() {
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.store.requestFullAccessToEvents()
            } catch {
                NSLog("MacIsland calendar access failed: \(error)")
            }
            self.refresh()
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }

    func refresh() {
        status = EKEventStore.authorizationStatus(for: .event)
        now = Date()
        guard hasAccess else {
            events = []
            return
        }
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-4 * 3600),
            end: now.addingTimeInterval(12 * 3600),
            calendars: nil
        )
        let current = now
        events = store.events(matching: predicate)
            .filter { event in
                !event.isAllDay
                    && event.endDate > current
                    && event.status != .canceled
                    && !(event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false)
            }
            .sorted { $0.startDate < $1.startDate }
            .prefix(3)
            .map(Self.makeEvent)

        let cal = Calendar.current
        let today = cal.startOfDay(for: current)
        let agendaEnd = cal.date(byAdding: .day, value: 15, to: today) ?? current.addingTimeInterval(15 * 86400)
        agenda = store.events(matching: store.predicateForEvents(withStart: today, end: agendaEnd, calendars: nil))
            .filter { event in
                event.status != .canceled
                    && (event.isAllDay || event.endDate > current)
                    && !(event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false)
            }
            .sorted { a, b in
                // By day, then all-day events first, then by time.
                let dayA = cal.startOfDay(for: max(a.startDate, today)), dayB = cal.startOfDay(for: max(b.startDate, today))
                if dayA != dayB { return dayA < dayB }
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                return a.startDate < b.startDate
            }
            .prefix(40)
            .map(Self.makeEvent)

        // Dots for last month, this month and the next two.
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: current)) ?? today
        let rangeStart = cal.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let rangeEnd = cal.date(byAdding: .month, value: 3, to: monthStart) ?? agendaEnd
        var days = Set<Date>()
        for event in store.events(matching: store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: nil)) where event.status != .canceled {
            var day = cal.startOfDay(for: event.startDate)
            let last = cal.startOfDay(for: event.endDate.addingTimeInterval(event.isAllDay ? -1 : 0))
            var guardCount = 0
            while day <= last && guardCount < 62 {
                days.insert(day)
                day = cal.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(1)
                guardCount += 1
            }
        }
        busyDays = days
    }

    /// Opens Calendar to add an event; it starts on today's view.
    func newEvent() {
        openCalendarApp()
    }

    private static func makeEvent(_ event: EKEvent) -> UpcomingEvent {
        let link = MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes])
        return UpcomingEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "Untitled event",
            start: event.startDate,
            end: event.endDate,
            location: event.location,
            color: event.calendar?.color ?? .systemOrange,
            meetingURL: link?.url,
            provider: link?.provider,
            isAllDay: event.isAllDay
        )
    }
}

/// Finds a video-call link in an event's URL, location or notes.
enum MeetingLink {
    private static let providers: [(host: String, name: String)] = [
        ("zoom.us", "Zoom"),
        ("meet.google.com", "Meet"),
        ("teams.microsoft.com", "Teams"),
        ("teams.live.com", "Teams"),
        ("webex.com", "Webex"),
        ("whereby.com", "Whereby"),
        ("meet.jit.si", "Jitsi")
    ]

    static func find(in texts: [String?]) -> (url: URL, provider: String)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for case let text? in texts where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                guard let url = match.url, let host = url.host?.lowercased() else { continue }
                if let provider = providers.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) {
                    return (url, provider.name)
                }
            }
        }
        return nil
    }
}
