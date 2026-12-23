import AppKit

/// A device connecting, like the iPhone's Dynamic Island when you open the AirPods case: the
/// device turns on the left of the camera and its battery ring fills on the right.
@MainActor
final class DeviceConnections: ObservableObject {
    struct Connection: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let symbol: String
        /// Lowest of the earbuds, or the device's own level. Nil until it's known.
        var battery: Int?
        /// True once the battery was looked up, whether or not the device reports one.
        var batteryChecked = false
    }

    @Published private(set) var current: Connection?

    private var hideTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var lastShown: [String: Date] = [:]

    func show(name: String, symbol: String, battery: Int? = nil) {
        // One island per device per connection: the audio route and the Bluetooth link both report it.
        if let last = lastShown[name], Date().timeIntervalSince(last) < 20 { return }
        lastShown[name] = Date()
        current = Connection(name: name, symbol: symbol, battery: battery, batteryChecked: battery != nil)

        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            self?.current = nil
        }
        guard battery == nil else { return }

        // AirPods report each bud and the case a moment after the link comes up, so ask twice.
        lookupTask?.cancel()
        lookupTask = Task { @MainActor [weak self] in
            for delay in [0.3, 2.2] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.current?.name == name else { return }
                let levels = await Task.detached { DeviceBatteries.read() }.value
                guard !Task.isCancelled, self.current?.name == name else { return }
                let match = levels.first { Self.same($0.name, name) }
                if let level = match?.lowest {
                    self.current?.battery = level
                    self.current?.batteryChecked = true
                    return
                }
            }
            self?.current?.batteryChecked = true
        }
    }

    func dismiss() {
        hideTask?.cancel()
        current = nil
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return x == y || x.contains(y) || y.contains(x)
    }

    /// The symbol for a device's name or kind, AirPods by model.
    static func symbol(for name: String, kind: String = "") -> String {
        DeviceBatteries.Device(name: name, kind: kind).symbol
    }
}
