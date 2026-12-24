import AppKit

/// Charging and low-battery alerts in the closed notch, laid out like the iPhone's:
/// "Charging" on the left with the level and the battery on the right; and when the battery runs
/// low, the battery on the left and "20% Battery" on the right.
@MainActor
final class PowerAlerts: ObservableObject {
    enum Kind: Equatable {
        case charging
        case low
    }

    struct Alert: Identifiable, Equatable {
        let id = UUID()
        let kind: Kind
        let level: Int
    }

    @Published private(set) var current: Alert?
    private var hideTask: Task<Void, Never>?

    func charging(level: Int) {
        show(Alert(kind: .charging, level: level), seconds: 3)
    }

    func low(level: Int) {
        show(Alert(kind: .low, level: level), seconds: 5)
    }

    func dismiss() {
        hideTask?.cancel()
        current = nil
    }

    private func show(_ alert: Alert, seconds: Double) {
        current = alert
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.current = nil
        }
    }
}
