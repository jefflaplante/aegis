#if !os(watchOS)
import Accelerate
import AegisCore
import AegisDesign
import AVFoundation
import AegisScene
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
    enum Failure: Error { case denied, noInput, deviceGone, unsupported, bluetoothOnly }

    /// Failures that do not pass by themselves: the hub stops asking and
    /// the views turn listening off. Any other is tried again.
    static func isLasting(_ error: Error) -> Bool {
        switch error {
        case Failure.denied, Failure.unsupported: return true
        default: return false
        }
    }

    /// The input value that means the Mac's own sound rather than a device.
    static let systemOutput = "aegis.system-output"

    /// Samples in one FFT: about 46 ms at 44.1 kHz, fine enough to tell
    /// the bass notes apart.
    static let size = 2048
    private static let log2n = vDSP_Length(11)

    #if os(iOS)
    private let engine = AVAudioEngine()
    #endif
    /// The input to listen to (a Core Audio device UID, Mac only); nil
    /// for the system's default input.
    private let deviceUID: String?
    private let shape = SpectrumBands()
    private let lock = NSLock()
    private var shaper = SpectrumShaper(count: SpectrumBands().count)
    /// Shaped spectra since the feed last took them, summed: a row is
    /// their mean, so it is steady rather than one 46 ms glimpse.
    private var sum: [Float]
    private var summed = 0
    private var loudAt: TimeInterval = 0
    /// The last time a block held anything but exact zeros. A muted input
    /// (or one with nothing routed to it) delivers exact zeros; a quiet
    /// room never does.
    private var signalAt: TimeInterval = 0
    /// When the input last delivered anything at all, zeros included.
    private var blockAt: TimeInterval = 0
    private var startedAt: TimeInterval = 0
    private var running = false

    // Touched by the audio thread only.
    private let setup: FFTSetup
    private let window: [Float]
    private var samples: [Float]
    private var filled = 0
    private var sinceLast = 0
    /// Room for a block mixed to one channel (a tap's blocks are small).
    private var mono = [Float](repeating: 0, count: 16384)

    /// Told what each spectrum cost the CPU.
    private let meter: RidgelineMeter?

    init?(deviceUID: String? = nil, meter: RidgelineMeter? = nil) {
        self.deviceUID = deviceUID?.isEmpty == true ? nil : deviceUID
        self.meter = meter
        guard let setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size, isHalfWindow: false)
        samples = Array(repeating: 0, count: Self.size)
        sum = Array(repeating: 0, count: shape.count)
    }

    deinit {
        stop()
        vDSP_destroy_fftsetup(setup)
    }

    #if os(macOS)
    /// The Mac's own sound, when that is what is listened to.
    private var systemTap: AnyObject?
    /// The input device, read directly (DeviceInputCapture.swift).
    private var capture: DeviceInputCapture?
    #endif

    /// Asks for the microphone if it has not been granted, then listens.
    /// The Mac's own sound needs no microphone: macOS asks about it itself
    /// on the first start.
    func start() async throws {
        #if os(macOS)
        if deviceUID == Self.systemOutput {
            try beginSystem()
            return
        }
        #endif
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.denied }
        try begin()
    }

    #if os(macOS)
    private func beginSystem() throws {
        guard #available(macOS 14.2, *) else { throw Failure.unsupported }
        guard claimStart() else { return }
        var started = false
        defer { if !started { abandonStart() } }
        let tap = SystemAudioTap()
        try tap.start { [weak self] data, channels, frames, rate in
            self?.take(interleaved: data, channels: channels, frames: frames, sampleRate: rate)
        }
        systemTap = tap
        started = true
    }
    #endif

    /// Marks the listener running, before its device is started. The lock
    /// is not held while the device starts: the first block of sound takes
    /// it, and a device whose start (or the stop after a failed one) waits
    /// for that block would wait for ever. False when it already runs.
    private func claimStart() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !running else { return false }
        running = true
        startedAt = ProcessInfo.processInfo.systemUptime
        signalAt = startedAt
        blockAt = 0
        return true
    }

    /// The device did not start.
    private func abandonStart() {
        lock.lock()
        running = false
        lock.unlock()
    }

    private func begin() throws {
        guard claimStart() else { return }
        var started = false
        defer { if !started { abandonStart() } }
        #if os(macOS)
        let device: AudioDeviceID
        if let deviceUID {
            // An input picked by name is used as it is, Bluetooth or not.
            guard let picked = AudioInputs.deviceID(uid: deviceUID) else { throw Failure.deviceGone }
            device = picked
        } else {
            // The default input, unless it is AirPods or another Bluetooth
            // microphone: opening that would drop what plays through them
            // to call quality (AudioInputs+Capture.swift).
            guard let quiet = AudioInputs.captureInput() else { throw Failure.bluetoothOnly }
            device = quiet
        }
        guard AudioInputs.inputChannels(device) > 0 else { throw Failure.noInput }
        // Only this device is opened: never an engine on the default input.
        let capture = DeviceInputCapture(device: device)
        try capture.start { [weak self] channel, count, rate, anything in
            self?.process(channel, count: count, sampleRate: rate, anything: anything)
        }
        self.capture = capture
        #else
        // Alongside whatever else plays, with the voice processing off (the
        // music as the room has it), and with AirPods kept on their music
        // profile: the microphone is the phone's own and what plays stays
        // in the AirPods at full quality. Without A2DP allowed, a session
        // that records moves every app's sound off them.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let input = engine.inputNode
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
        #endif
        started = true
    }

    func stop() {
        lock.lock()
        let was = running
        running = false
        lock.unlock()
        guard was else { return }
        #if os(macOS)
        if #available(macOS 14.2, *), let tap = systemTap as? SystemAudioTap {
            tap.stop()
        }
        systemTap = nil
        capture?.stop()
        capture = nil
        #else
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        #endif
    }

    /// What the input is doing.
    enum Hearing: Equatable {
        /// Sound above the quiet level.
        case sound
        /// Only a faint signal for a while: a quiet room, music paused.
        case quiet
        /// Exact zeros for a while: the input is muted or nothing reaches it.
        case silent
        case stopped
    }

    func hearing(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Hearing {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return .stopped }
        if now - signalAt > 1.5 { return .silent }
        if now - loudAt > RidgelineTile.quietAfter { return .quiet }
        return .sound
    }

    /// Started, but the input has delivered nothing (not even zeros) for
    /// `seconds`: the audio engine or the system tap stopped under it, as
    /// when another app changes the device's format or the default device
    /// changes. It does not come back by itself; start a new listener.
    func stalled(after seconds: TimeInterval = 2, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.lock()
        let isRunning = running, last = max(blockAt, startedAt)
        lock.unlock()
        guard isRunning else { return false }
        #if os(macOS)
        // The device's sample rate changed: the bands would be wrong.
        if capture?.changed == true { return true }
        #endif
        return now - last > seconds
    }

    /// The mean of the spectra since the last call; nil when none came.
    func drain() -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard summed > 0 else { return nil }
        let mean = sum.map { $0 / Float(summed) }
        for i in sum.indices { sum[i] = 0 }
        summed = 0
        return mean
    }

    // MARK: On the audio thread

    /// One block of sound from the tap (internal for the cost test).
    func take(_ buffer: AVAudioPCMBuffer, sampleRate: Double) {
        guard let channels = buffer.floatChannelData, buffer.format.channelCount > 0 else { return }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        // An audio interface has many inputs and the music may be on any
        // of them: follow whichever is loudest in this block.
        var channel = channels[0]
        var loudest: Float = -1
        var anything = false
        for c in 0..<Int(buffer.format.channelCount) {
            var rms: Float = 0
            vDSP_rmsqv(channels[c], 1, &rms, vDSP_Length(count))
            if rms > loudest { loudest = rms; channel = channels[c] }
            if rms > 0 { anything = true }
        }
        process(channel, count: count, sampleRate: sampleRate, anything: anything)
    }

    /// One block of interleaved sound (the Mac's own output, from a
    /// process tap): the channels averaged into one.
    func take(interleaved data: UnsafePointer<Float>, channels: Int, frames count: Int, sampleRate: Double) {
        guard channels > 0, count > 0 else { return }
        if mono.count < count { return }  // never grows on the audio thread
        mono.withUnsafeMutableBufferPointer { out in
            let m = out.baseAddress!
            vDSP_vclr(m, 1, vDSP_Length(count))
            for c in 0..<channels {
                vDSP_vadd(data + c, vDSP_Stride(channels), m, 1, m, 1, vDSP_Length(count))
            }
            var scale = 1 / Float(channels)
            vDSP_vsmul(m, 1, &scale, m, 1, vDSP_Length(count))
            var peak: Float = 0
            vDSP_maxmgv(m, 1, &peak, vDSP_Length(count))
            process(m, count: count, sampleRate: sampleRate, anything: peak > 0)
        }
    }

    private func process(_ channel: UnsafePointer<Float>, count: Int, sampleRate: Double, anything: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        blockAt = now
        if anything { signalAt = now }
        lock.unlock()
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
        let started = meter == nil ? 0 : RidgelineMeter.threadCPUMs()
        let bands = shape.bands(magnitudes: magnitudes(), binWidth: sampleRate / Double(Self.size))
        let shaped = shaper.shape(bands)
        if let meter { meter.analysis(cpuMs: RidgelineMeter.threadCPUMs() - started) }
        lock.lock()
        for i in sum.indices where i < shaped.count { sum[i] += shaped[i] }
        summed += 1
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

/// The rows the Ridgeline tile draws: a new row `rowsPerSecond` times a
/// second, the mean of what the input heard since the last one. With no
/// sound (not listening, a quiet or silent input) the rows ease down flat,
/// and once they are flat the feed is `settled`: the tile stops drawing
/// until sound comes back.
///
/// The renderer asks for frames on its own thread and the tile asks how
/// things stand on the main thread: one lock covers both.
final class RidgelineFeed: RidgelineSource, @unchecked Sendable {
    /// As many rows as the tallest view shows: a short one draws only the
    /// newest of them.
    static let rows = 120

    private let lock = NSLock()
    private var history = SpectrumHistory(rows: rows, bands: SpectrumBands().count)
    /// Eases each row towards the next: rises quickly, falls gently.
    private var ease = SpectrumSmoother(count: SpectrumBands().count, attack: 0.65, release: 0.35)
    private var lastRow: CFTimeInterval?
    private var current: RoomSpectrumListener?

    var listener: RoomSpectrumListener? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func listen(_ listener: RoomSpectrumListener?) {
        lock.lock()
        current = listener
        lock.unlock()
    }

    /// What the input is doing just now.
    var hearing: RoomSpectrumListener.Hearing { listener?.hearing() ?? .stopped }

    /// Every line lies flat and no sound is coming: nothing would move.
    var settled: Bool {
        guard hearing != .sound else { return false }
        lock.lock()
        defer { lock.unlock() }
        return (history.ordered().max() ?? 0) < 0.004
    }

    func frame(at time: CFTimeInterval) -> RidgelineFrame {
        lock.lock()
        defer { lock.unlock() }
        let step = 1 / RidgelineTile.rowsPerSecond
        var last = lastRow ?? time
        // Back after a pause: start from now rather than catch up.
        if time - last > Double(Self.rows) * step { last = time - step }
        while time - last >= step {
            last += step
            history.push(ease.feed(next()))
        }
        lastRow = last
        return RidgelineFrame(
            rows: history.rows, bands: history.bands, values: history.ordered(),
            scroll: Float((time - last) / step))
    }

    /// Under the lock.
    private func next() -> [Float] {
        let heard = current?.drain()
        guard let heard, current?.hearing() == .sound else { return Array(repeating: 0, count: history.bands) }
        return heard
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

    /// Whether the input says it is muted (or turned all the way down).
    /// Nil when it does not say: many audio interfaces do not.
    static func muted(uid: String?) -> Bool? {
        guard let device = uid.flatMap(deviceID(uid:)) ?? captureInput() else { return nil }
        var mute: UInt32 = 0
        if read(device, kAudioDevicePropertyMute, &mute) { return mute != 0 }
        var volume: Float32 = 1
        if read(device, kAudioDevicePropertyVolumeScalar, &volume) { return volume <= 0 }
        return nil
    }

    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    /// An input-side property of the device's main element.
    private static func read<T: BitwiseCopyable>(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
    }

    static func deviceID(uid: String) -> AudioDeviceID? {
        allDevices().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func allDevices() -> [AudioDeviceID] {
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

    static func inputChannels(_ device: AudioDeviceID) -> Int {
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

    static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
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

#if !os(watchOS)
/// The one input every Ridgeline view listens through. Views join while
/// they want sound and leave when they stop; the input runs while any view
/// is joined. Two engines opening the same audio interface at once (the
/// tile and the now-playing strip, or the Mac's band) can leave one of them
/// delivering nothing, so there is only ever one, and one feed of rows
/// that all of them draw.
///
/// One driver owns the input: it alone starts and stops listeners, one
/// after another, so a new one never opens the device while the last is
/// still starting or stopping. It keeps the input a moment after the last
/// view leaves, so a page change (which takes the views down and puts them
/// back) does not restart it. A start that fails for a passing reason (the
/// device busy, AirPods the only microphone, an input unplugged) is tried
/// again with the reason in the caption; only a refusal that lasts (the
/// microphone denied) stops it and turns listening off.
@MainActor
final class RidgelineHub {
    static let shared = RidgelineHub()

    let feed = RidgelineFeed()
    /// Why the input cannot run at all, until a view joins again. The views
    /// turn listening off when they see it.
    private(set) var problem: String?
    /// Why the input is not running just now, while it is tried again.
    private(set) var waiting: String?

    /// How long the input outlives the last view: longer than a page
    /// change takes to put the views back.
    static let linger: TimeInterval = 2
    /// Between tries after a failed start, doubling up to `retryMax`.
    static let retryMin: TimeInterval = 1
    static let retryMax: TimeInterval = 8

    /// Every join, in order, and the input it asked for. The last chooses
    /// the input (they share one setting, so they agree). A join has its
    /// own token, so a view's old run leaving late never takes out its new
    /// one.
    private var users: [(token: UUID, input: String)] = []
    private var meter: RidgelineMeter?
    private var driver: Task<Void, Never>?
    /// Bumped by every join and leave, so the driver wakes early.
    private var generation = 0

    /// Joins and returns the token to leave with.
    func join(input: String, meter: RidgelineMeter?) -> UUID {
        let token = UUID()
        users.append((token, input))
        if self.meter == nil { self.meter = meter }
        if problem != nil { problem = nil }
        generation += 1
        if driver == nil {
            driver = Task { [weak self] in await self?.drive() }
        }
        return token
    }

    func leave(_ token: UUID) {
        users.removeAll { $0.token == token }
        generation += 1
    }

    /// The input the views want now; nil when none is joined.
    private var wanted: String? { users.last?.input }

    private func drive() async {
        var current: RoomSpectrumListener?
        var currentInput: String?
        var idleSince: TimeInterval?
        var retryAt: TimeInterval = 0
        var retryDelay = Self.retryMin
        let clock = { ProcessInfo.processInfo.systemUptime }

        func stopCurrent() {
            current?.stop()
            if let current, feed.listener === current { feed.listen(nil) }
            current = nil
            currentInput = nil
        }

        while true {
            let want = wanted
            let now = clock()
            if want == nil {
                if idleSince == nil { idleSince = now }
                if now - (idleSince ?? now) >= Self.linger { break }
            } else {
                idleSince = nil
            }
            // Another input chosen, or this one stopped delivering (an
            // engine or tap stopped under it, the device's rate changed, the
            // device unplugged): let it go.
            if let listener = current, (want != nil && want != currentInput) || listener.stalled() {
                let wasStalled = want == currentInput
                stopCurrent()
                if wasStalled { retryAt = clock() + 0.3 }
            }
            if current == nil, let want, clock() >= retryAt {
                guard let listener = RoomSpectrumListener(deviceUID: want, meter: meter) else {
                    problem = "no microphone"
                    break
                }
                do {
                    try await listener.start()
                    if wanted == want {
                        current = listener
                        currentInput = want
                        feed.listen(listener)
                        waiting = nil
                        retryDelay = Self.retryMin
                    } else {
                        // The views changed their minds while it started.
                        listener.stop()
                    }
                } catch let error where RoomSpectrumListener.isLasting(error) {
                    listener.stop()
                    problem = Self.describe(error, input: want)
                    waiting = nil
                    break
                } catch {
                    listener.stop()
                    waiting = Self.describe(error, input: want)
                    retryAt = clock() + retryDelay
                    retryDelay = min(Self.retryMax, retryDelay * 2)
                }
                continue
            }
            let seen = generation
            // A quarter second between looks, cut short by a join or leave.
            for _ in 0..<5 where generation == seen {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        stopCurrent()
        waiting = nil
        driver = nil
        meter = nil
        // Joined again in the moment it took to stop: start over.
        if !users.isEmpty, problem == nil {
            driver = Task { [weak self] in await self?.drive() }
        }
    }

    private static func describe(_ error: Error, input: String) -> String {
        switch error {
        case RoomSpectrumListener.Failure.denied: return "microphone is off for Aegis"
        case RoomSpectrumListener.Failure.deviceGone: return "that input is not connected · waiting for it"
        case RoomSpectrumListener.Failure.unsupported: return "needs macOS 14.2"
        case RoomSpectrumListener.Failure.bluetoothOnly:
            return "the only microphone is Bluetooth · waiting for another, or pick an input"
        default:
            return input == RoomSpectrumListener.systemOutput
                ? "could not hear this Mac · trying again" : "the microphone could not start · trying again"
        }
    }
}
#endif
