import SwiftUI
import AppKit
import CoreAudio
import EventKit

/// Apple Reminders, read and ticked off from the notch. Changes sync through iCloud like any Reminders edit.
@MainActor
final class RemindersStore: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let due: Date?
        let listName: String
        let color: NSColor
        var isDone: Bool
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .reminder)

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    var hasAccess: Bool { status == .fullAccess }

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func requestAccess() {
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.store.requestFullAccessToReminders()
            self.refresh()
        }
    }

    func refresh() {
        status = EKEventStore.authorizationStatus(for: .reminder)
        guard hasAccess else { items = []; return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] reminders in
            let mapped = (reminders ?? []).map { reminder in
                Item(
                    id: reminder.calendarItemIdentifier,
                    title: reminder.title ?? "Reminder",
                    due: reminder.dueDateComponents?.date,
                    listName: reminder.calendar?.title ?? "",
                    color: reminder.calendar?.color ?? .systemOrange,
                    isDone: reminder.isCompleted
                )
            }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.items = mapped }
            }
        }
    }

    func complete(_ item: Item) {
        guard let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        reminder.isCompleted = true
        try? store.save(reminder, commit: true)
        withAnimation(.spring(duration: 0.35)) { items.removeAll { $0.id == item.id } }
    }

    func add(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, hasAccess, let list = store.defaultCalendarForNewReminders() else { return }
        let reminder = EKReminder(eventStore: store)
        reminder.title = trimmed
        reminder.calendar = list
        try? store.save(reminder, commit: true)
        refresh()
    }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}


/// Battery levels for Bluetooth devices, including each AirPod and the case, from System Information.
@MainActor
final class DeviceBatteries: ObservableObject {
    struct Device: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let kind: String
        var main: Int? = nil
        var left: Int? = nil
        var right: Int? = nil
        var caseLevel: Int? = nil

        var lowest: Int? { [main, left, right].compactMap { $0 }.min() }

        var symbol: String {
            let lower = name.lowercased()
            if lower.contains("airpods max") { return "airpodsmax" }
            if lower.contains("airpods pro") { return "airpodspro" }
            if lower.contains("airpods") { return "airpods" }
            if lower.contains("beats") || kind.contains("headphones") || kind.contains("headset") { return "headphones" }
            if lower.contains("keyboard") || kind.contains("keyboard") { return "keyboard.fill" }
            if lower.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
            if lower.contains("mouse") || kind.contains("mouse") { return "magicmouse.fill" }
            if lower.contains("controller") || kind.contains("gamepad") { return "gamecontroller.fill" }
            if kind.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
            return "dot.radiowaves.left.and.right"
        }
    }

    @Published private(set) var devices: [Device] = []
    var onLowBattery: ((Device, Int) -> Void)?

    private var timer: Timer?
    private var warned: Set<String> = []
    private var loading = false

    func start() {
        refresh()
        // System Information is slow to ask, so once every two minutes is plenty.
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached {
            let found = Self.read()
            await MainActor.run {
                self.loading = false
                self.devices = found
                for device in found {
                    guard let level = device.lowest else { continue }
                    if level <= 15 {
                        if !self.warned.contains(device.name) {
                            self.warned.insert(device.name)
                            self.onLowBattery?(device, level)
                        }
                    } else if level >= 30 {
                        self.warned.remove(device.name)
                    }
                }
            }
        }
    }

    nonisolated static func read() -> [Device] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "basic"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = json["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var result: [Device] = []
        for section in sections {
            guard let connected = section["device_connected"] as? [[String: Any]] else { continue }
            for entry in connected {
                for (name, value) in entry {
                    guard let info = value as? [String: Any] else { continue }
                    func level(_ key: String) -> Int? {
                        guard let text = info[key] as? String else { return nil }
                        return Int(text.filter(\.isNumber))
                    }
                    let device = Device(
                        name: name,
                        kind: (info["device_minorType"] as? String ?? "").lowercased(),
                        main: level("device_batteryLevelMain"),
                        left: level("device_batteryLevelLeft"),
                        right: level("device_batteryLevelRight"),
                        caseLevel: level("device_batteryLevelCase")
                    )
                    result.append(device)
                }
            }
        }
        return result
    }
}

/// Audio outputs, for the picker in the player.
enum AudioOutputs {
    struct Output: Identifiable, Hashable {
        let id: AudioDeviceID
        let name: String
    }

    static func all() -> [Output] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let status = withUnsafeMutablePointer(to: &name) { AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, $0) }
            guard status == noErr, let value = name?.takeRetainedValue() as String? else { return nil }
            return Output(id: id, name: value)
        }
    }

    static func current() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    static func select(_ id: AudioDeviceID) {
        var device = id
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &device)
    }
}
