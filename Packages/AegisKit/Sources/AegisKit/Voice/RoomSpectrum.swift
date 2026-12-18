#if !os(watchOS)
import Accelerate
import AegisCore
import AegisDesign
import AVFoundation
import Foundation
#if os(macOS)
import CoreAudio
#endif

/// Listens to the room through the microphone and keeps the latest
/// spectrum of what it hears: what the Ridgeline tile follows when music
/// plays on speakers the app cannot reach (Sonos, a Connect device).
///
/// Nothing is recorded or sent anywhere. Each block of sound becomes 64
/// numbers on the audio thread and the sound itself is dropped.
final class RoomSpectrumListener: @unchecked Sendable {
    enum Failure: Error { case denied, noInput, deviceGone }

    /// Samples in one FFT: about 46 ms at 44.1 kHz, fine enough to tell
    /// the bass notes apart.
    static let size = 2048
    private static let log2n = vDSP_Length(11)

    private let engine = AVAudioEngine()
    /// The input to listen to (a Core Audio device UID, Mac only); nil
    /// for the system's default input.
    private let deviceUID: String?
    private let shape = SpectrumBands()
    private let lock = NSLock()
    private var smoother = SpectrumSmoother(count: SpectrumBands().count)
    private var latest: [Float]
    private var loudAt: TimeInterval = 0
    private var running = false

    // Touched by the audio thread only.
    private let setup: FFTSetup
    private let window: [Float]
    private var samples: [Float]
    private var filled = 0
    private var sinceLast = 0

    init?(deviceUID: String? = nil) {
        self.deviceUID = deviceUID?.isEmpty == true ? nil : deviceUID
        guard let setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size, isHalfWindow: false)
        samples = Array(repeating: 0, count: Self.size)
        latest = Array(repeating: 0, count: shape.count)
    }

    deinit {
        stop()
        vDSP_destroy_fftsetup(setup)
    }

    /// Asks for the microphone if it has not been granted, then listens.
    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.denied }
        try begin()
    }

    private func begin() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !running else { return }
        #if os(iOS)
        // Alongside whatever else plays, and with the voice processing off:
        // the music as the room has it.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)
        #endif
        let input = engine.inputNode
        #if os(macOS)
        if let deviceUID {
            guard var device = AudioInputs.deviceID(uid: deviceUID), let unit = input.audioUnit else {
                throw Failure.deviceGone
            }
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw Failure.deviceGone }
        }
        #endif
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        let rate = format.sampleRate
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.take(buffer, sampleRate: rate)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
    }

    func stop() {
        lock.lock()
        let was = running
        running = false
        lock.unlock()
        guard was else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// The latest spectrum, and whether the room has been quiet for a while.
    func current(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (bands: [Float], quiet: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (latest, !running || now - loudAt > RidgelineTile.quietAfter)
    }

    // MARK: On the audio thread

    private func take(_ buffer: AVAudioPCMBuffer, sampleRate: Double) {
        guard let channels = buffer.floatChannelData, buffer.format.channelCount > 0 else { return }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        // An audio interface has many inputs and the music may be on any
        // of them: follow whichever is loudest in this block.
        var channel = channels[0]
        var loudest: Float = -1
        for c in 0..<Int(buffer.format.channelCount) {
            var rms: Float = 0
            vDSP_rmsqv(channels[c], 1, &rms, vDSP_Length(count))
            if rms > loudest { loudest = rms; channel = channels[c] }
        }
        // Keep the last `size` samples, newest at the end.
        if count >= Self.size {
            samples.withUnsafeMutableBufferPointer { out in
                out.baseAddress!.update(from: channel + (count - Self.size), count: Self.size)
            }
        } else {
            samples.removeFirst(count)
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        }
        filled = min(Self.size, filled + count)
        sinceLast += count
        // About thirty spectra a second, whatever the block size.
        guard filled == Self.size, Double(sinceLast) >= sampleRate / 30 else { return }
        sinceLast = 0
        let bands = shape.bands(magnitudes: magnitudes(), binWidth: sampleRate / Double(Self.size))

        lock.lock()
        let smoothed = smoother.feed(bands)
        latest = smoothed
        if (bands.max() ?? 0) > RidgelineTile.quietLevel { loudAt = ProcessInfo.processInfo.systemUptime }
        lock.unlock()
    }

    /// The amplitude of each bin, a full-scale sine reading about 1.
    private func magnitudes() -> [Float] {
        let n = Self.size, half = n / 2
        var windowed = [Float](repeating: 0, count: n)
        vDSP.multiply(samples, window, result: &windowed)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var out = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBufferPointer { w in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &out, 1, vDSP_Length(half))
            }
        }
        // zrip doubles, the Hann window halves: 2 / n brings a full-scale
        // sine to about 1.
        vDSP.multiply(2 / Float(n), out, result: &out)
        return out
    }
}

/// The rows the Ridgeline tile draws: a new spectrum `rowsPerSecond` times
/// a second, from the room while listening and it is not quiet, otherwise
/// drifting lines that only look like music.
@MainActor
final class RidgelineFeed: RidgelineSource {
    static let rows = 36

    private var history = SpectrumHistory(rows: rows, bands: SpectrumBands().count)
    /// Blends one source into the other when the room falls quiet or the
    /// music starts.
    private var blend = SpectrumSmoother(count: SpectrumBands().count, attack: 0.55, release: 0.3)
    private var lastRow: CFTimeInterval?
    private(set) var listener: RoomSpectrumListener?

    /// Whether the rows follow the room just now (listening, and it is not quiet).
    private(set) var hearing = false

    func listen(_ listener: RoomSpectrumListener?) {
        self.listener = listener
    }

    nonisolated func frame(at time: CFTimeInterval) -> RidgelineFrame {
        MainActor.assumeIsolated { make(at: time) }
    }

    private func make(at time: CFTimeInterval) -> RidgelineFrame {
        let step = 1 / RidgelineTile.rowsPerSecond
        if lastRow == nil {
            // Fill the screen at once instead of growing from nothing.
            for k in stride(from: Self.rows, to: 0, by: -1) {
                history.push(blend.feed(SyntheticSpectrum.bands(count: history.bands, time: time - Double(k) * step, energy: 0.7)))
            }
            lastRow = time
        }
        var last = lastRow ?? time
        // Back after a pause: start from now rather than catch up.
        if time - last > Double(Self.rows) * step { last = time - step }
        while time - last >= step {
            last += step
            history.push(blend.feed(spectrum(at: last)))
        }
        lastRow = last
        return RidgelineFrame(
            rows: history.rows, bands: history.bands, values: history.ordered(),
            scroll: Float((time - last) / step))
    }

    private func spectrum(at time: CFTimeInterval) -> [Float] {
        if let listener {
            let now = listener.current()
            hearing = !now.quiet
            if hearing { return now.bands }
        } else {
            hearing = false
        }
        return SyntheticSpectrum.bands(count: history.bands, time: time, energy: 0.7)
    }
}
#endif

#if os(macOS)
/// The Mac's audio inputs: the built-in microphone, an audio interface.
enum AudioInputs {
    struct Device: Identifiable, Hashable {
        var id: String { uid }
        let uid: String
        let name: String
    }

    /// Every device with at least one input channel, by name.
    static func list() -> [Device] {
        allDevices().compactMap { device in
            guard inputChannels(device) > 0, let uid = string(device, kAudioDevicePropertyDeviceUID),
                  let name = string(device, kAudioObjectPropertyName) else { return nil }
            return Device(uid: uid, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func deviceID(uid: String) -> AudioDeviceID? {
        allDevices().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    private static func inputChannels(_ device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
#endif
