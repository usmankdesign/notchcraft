import Accelerate
import AppKit
import CoreAudio

/// Live audio levels for the music wave, from a Core Audio process tap on everything the Mac plays
/// (macOS 14.2 and later). The tap only listens: nothing is recorded, saved or sent anywhere, and the
/// sound itself is untouched. macOS asks once for permission to capture system audio.
///
/// When the tap isn't available or permission is declined, `bands` stays nil and the wave falls back
/// to a smooth, organic animation.
@MainActor
final class AudioSpectrum: ObservableObject {
    static let bandCount = 7

    /// 0...1 per band, low to high frequencies, or nil when there is no live audio.
    @Published private(set) var bands: [Double]?

    private let tap = SpectrumTap()
    private var timer: Timer?
    private var smoothed = [Double](repeating: 0, count: AudioSpectrum.bandCount)
    private var silentSince: Date?

    func setRunning(_ running: Bool) {
        if running {
            guard timer == nil else { return }
            guard tap.start() else { bands = nil; return }
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pull() }
            }
        } else {
            timer?.invalidate()
            timer = nil
            tap.stop()
            bands = nil
            smoothed = smoothed.map { _ in 0 }
        }
    }

    private func pull() {
        guard let raw = tap.latest() else { return }
        // Fast attack, slower release: the bars jump with the beat and settle like Apple's.
        for i in 0..<smoothed.count {
            let target = raw[i]
            smoothed[i] = target > smoothed[i] ? smoothed[i] * 0.35 + target * 0.65 : smoothed[i] * 0.82 + target * 0.18
        }
        let loud = smoothed.contains { $0 > 0.04 }
        if loud { silentSince = nil } else if silentSince == nil { silentSince = Date() }
        // A tap that has heard nothing for a few seconds (permission declined, or another device) gives way to the animation.
        if let since = silentSince, Date().timeIntervalSince(since) > 3 { bands = nil } else { bands = smoothed }
    }
}

/// The Core Audio side, off the main actor. The IO block writes band levels; the main actor reads them.
final class SpectrumTap: @unchecked Sendable {
    private let lock = NSLock()
    private var levels = [Double](repeating: 0, count: AudioSpectrum.bandCount)
    private var fresh = false

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "app.notchcraft.spectrum", qos: .userInteractive)

    private static let fftSize = 512
    private var dft: vDSP_DFT_Setup?
    private var window = [Float](repeating: 0, count: SpectrumTap.fftSize)
    private var ring = [Float](repeating: 0, count: SpectrumTap.fftSize)
    private var ringFill = 0

    func latest() -> [Double]? {
        lock.lock(); defer { lock.unlock() }
        guard fresh else { return nil }
        return levels
    }

    func start() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        if procID != nil { return true }
        dft = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(Self.fftSize), .FORWARD)
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return false }

        guard let outputUID = Self.defaultOutputUID() else { stop(); return false }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notchcraft Levels",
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
            self?.process(input)
        }
        guard status == noErr, let procID, AudioDeviceStart(aggregateID, procID) == noErr else { stop(); return false }
        return true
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
        if let dft { vDSP_DFT_DestroySetup(dft) }
        dft = nil
        lock.lock(); fresh = false; lock.unlock()
    }

    private func process(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, let data = first.mData else { return }
        let channels = max(1, Int(first.mNumberChannels))
        let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        let samples = data.assumingMemoryBound(to: Float.self)
        // Mix to mono and fill the analysis window.
        var i = 0
        while i + channels <= count {
            var sum: Float = 0
            for c in 0..<channels { sum += samples[i + c] }
            ring[ringFill] = sum / Float(channels)
            ringFill += 1
            if ringFill == Self.fftSize { analyze(); ringFill = 0 }
            i += channels
        }
    }

    private func analyze() {
        guard let dft else { return }
        let n = Self.fftSize, half = n / 2
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(ring, 1, window, 1, &windowed, 1, vDSP_Length(n))
        var realIn = [Float](repeating: 0, count: half), imagIn = [Float](repeating: 0, count: half)
        for k in 0..<half { realIn[k] = windowed[2 * k]; imagIn[k] = windowed[2 * k + 1] }
        var realOut = [Float](repeating: 0, count: half), imagOut = [Float](repeating: 0, count: half)
        vDSP_DFT_Execute(dft, realIn, imagIn, &realOut, &imagOut)

        // Seven bands an octave wide, from bass to treble (bin 1 is about 90 Hz at 48 kHz).
        var result = [Double](repeating: 0, count: AudioSpectrum.bandCount)
        for band in 0..<AudioSpectrum.bandCount {
            let lo = 1 << band, hi = min(half, 2 << band)
            var energy: Float = 0
            for k in lo..<hi { energy += realOut[k] * realOut[k] + imagOut[k] * imagOut[k] }
            let rms = sqrt(energy / Float(hi - lo)) / Float(n)
            let db = 20 * log10(max(rms, 1e-7))
            // -62 dB is silence, -14 dB is loud; higher bands get a lift so treble moves too.
            let lift = Float(band) * 2.2
            result[band] = Double(min(1, max(0, (db + 62 + lift) / 48)))
        }
        lock.lock()
        levels = result
        fresh = true
        lock.unlock()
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
