import Combine
import Foundation

/// The live activity picked in the Live Activities panel to own the closed notch while it runs.
/// Without one, the notch picks by priority: calls, agents, timers, music, then everything else.
@MainActor
final class ActivityFocus: ObservableObject {
    @Published private(set) var key: String?

    func toggle(_ key: String) {
        self.key = self.key == key ? nil : key
    }

    func clear() { key = nil }
}
