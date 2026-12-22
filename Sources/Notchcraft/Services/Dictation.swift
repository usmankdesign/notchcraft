import AppKit
import AVFoundation
import Speech

/// Voice to text from the notch: press ⌥⇧Space, speak, press it again, and the words are typed into
/// whatever app you were using. Recognition runs on this Mac when the language supports it.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var transcript = ""
    @Published private(set) var level: Double = 0

    /// Shows or updates the "Listening" activity in the notch, or ends it with nil.
    var onActivity: ((String?, Date?) -> Void)?
    var onNotice: ((String, String?, String) -> Void)?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var startedAt: Date?
    private var targetApp: NSRunningApplication?

    func toggle() {
        isListening ? finish() : begin()
    }

    private func begin() {
        targetApp = NSWorkspace.shared.frontmostApplication
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard status == .authorized else {
                    self.onNotice?("Dictation needs permission", "Allow Speech Recognition for Notchcraft in Privacy & Security", "mic.slash.fill")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    Task { @MainActor in
                        if granted { self.startEngine() }
                        else { self.onNotice?("Dictation needs the microphone", "Allow it for Notchcraft in Privacy & Security", "mic.slash.fill") }
                    }
                }
            }
        }
    }

    private func startEngine() {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer, recognizer.isAvailable else {
            onNotice?("Dictation isn't available", "Speech recognition for your language isn't ready on this Mac", "mic.slash.fill")
            return
        }
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.rms(buffer)
            Task { @MainActor in self?.level = level }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            onNotice?("Couldn't start the microphone", error.localizedDescription, "mic.slash.fill")
            return
        }
        transcript = ""
        isListening = true
        startedAt = Date()
        onActivity?("Listening…", startedAt)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let text {
                    self.transcript = text
                    if self.isListening { self.onActivity?(String(text.suffix(48)), self.startedAt) }
                }
                if error != nil || final, !self.isListening { self.insert() }
            }
        }
    }

    private func finish() {
        guard isListening else { return }
        isListening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        onActivity?(nil, nil)
        // The final result arrives a moment later; insert then, or after a short wait at most.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            self?.insert()
        }
    }

    private var inserted = false

    private func insert() {
        guard !inserted else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        task?.cancel()
        task = nil
        request = nil
        inserted = true
        defer { Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(2)); self?.inserted = false } }
        guard !text.isEmpty else { return }
        let board = NSPasteboard.general
        let previous = board.string(forType: .string)
        board.clearContents()
        board.setString(text, forType: .string)
        guard AXIsProcessTrusted() else {
            onNotice?("Copied what you said", "Press ⌘V to paste. Allow Accessibility to type it for you.", "doc.on.clipboard")
            return
        }
        targetApp?.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            Self.pressCommandV()
            try? await Task.sleep(for: .milliseconds(400))
            if let previous {
                board.clearContents()
                board.setString(previous, forType: .string)
            }
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(count))
        return Double(min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 45)))
    }
}
