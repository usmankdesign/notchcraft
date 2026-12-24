import AppKit

/// Charging and low-battery alerts in the closed notch, laid out like the iPhone's:
/// "Charging" on the left with the level and a small battery on the right; and when the battery
/// runs low, the battery on the left, "20% Battery" on the right, and a line underneath to turn on
/// Low Power Mode.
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
        /// For a low battery: Low Power Mode is already on, so there's nothing to offer.
        let lowPowerOn: Bool

        var offersLowPower: Bool { kind == .low && !lowPowerOn }
    }

    @Published private(set) var current: Alert?
    private var hideTask: Task<Void, Never>?

    func charging(level: Int) {
        show(Alert(kind: .charging, level: level, lowPowerOn: ProcessInfo.processInfo.isLowPowerModeEnabled), seconds: 3)
    }

    func low(level: Int) {
        show(Alert(kind: .low, level: level, lowPowerOn: ProcessInfo.processInfo.isLowPowerModeEnabled), seconds: 6)
    }

    func dismiss() {
        hideTask?.cancel()
        current = nil
    }

    /// Turns on Low Power Mode. macOS asks for an administrator's password, as it does in Settings.
    func turnOnLowPowerMode() {
        dismiss()
        Task.detached(priority: .userInitiated) {
            let script = NSAppleScript(source: "do shell script \"/usr/bin/pmset -a lowpowermode 1\" with administrator privileges")
            var error: NSDictionary?
            script?.executeAndReturnError(&error)
        }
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
