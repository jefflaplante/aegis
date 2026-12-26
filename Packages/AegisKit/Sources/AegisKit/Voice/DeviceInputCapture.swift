#if os(macOS)
import Accelerate
import AegisScene
import CoreAudio
import Foundation

/// One input device read directly through Core Audio, for the Ridgeline
/// on the Mac: an IO proc on that device and nothing else.
///
/// Not AVAudioEngine: an engine's input node is made on the system's
/// default input before it can be pointed at another device, and when
/// AirPods are connected the default input is their microphone. Making
/// it is enough to move them to their call profile, so whatever plays
/// through them drops to call quality, and the Ridgeline did that again at
/// every restart (a page change, a stall). Here the only device ever
/// opened is the one asked for; the default input and the output are
/// never touched.
///
/// Each block goes to `onBlock` on a private serial queue as the loudest
/// channel of the block (an interface may carry the music on any of its
/// inputs), and is dropped there.
final class DeviceInputCapture {
    enum Failure: Error { case format, start(OSStatus) }

    /// One channel's samples, the frame count, the sample rate, and
    /// whether any channel held anything but exact zeros.
    typealias Block = @Sendable (UnsafePointer<Float>, Int, Double, Bool) -> Void

    private let device: AudioDeviceID
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "aegis.ridgeline.device-input", qos: .userInteractive)
    private let lock = NSLock()
    private var changedFlag = false
    private var rateListener: AudioObjectPropertyListenerBlock?
    private var rateAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    /// Room for the loudest channel of a block. Never grows on the queue.
    private var mono = [Float](repeating: 0, count: 16384)

    init(device: AudioDeviceID) {
        self.device = device
    }

    deinit { stop() }

    /// The device's sample rate changed since the start: the spectrum's
    /// bands would be read at the wrong frequencies. Start a new capture.
    var changed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return changedFlag
    }

    func start(_ onBlock: @escaping Block) throws {
        guard Self.inputIsFloat(device) else { throw Failure.format }
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &rateAddress, 0, nil, &size, &rate) == noErr, rate > 0 else {
            throw Failure.format
        }
        let sampleRate = Double(rate)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock()
            self.changedFlag = true
            self.lock.unlock()
        }
        if AudioObjectAddPropertyListenerBlock(device, &rateAddress, queue, listener) == noErr {
            rateListener = listener
        }

        var proc: AudioDeviceIOProcID?
        var status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
            self?.deliver(input, rate: sampleRate, onBlock)
        }
        guard status == noErr, let proc else { stop(); throw Failure.start(status) }
        procID = proc
        status = AudioDeviceStart(device, proc)
        guard status == noErr else { stop(); throw Failure.start(status) }
    }

    func stop() {
        if let procID {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        procID = nil
        if let rateListener {
            AudioObjectRemovePropertyListenerBlock(device, &rateAddress, queue, rateListener)
        }
        rateListener = nil
    }

    /// On the queue: the loudest channel of every buffer of the block.
    private func deliver(_ input: UnsafePointer<AudioBufferList>, rate: Double, _ onBlock: Block) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var best: UnsafePointer<Float>?
        var bestStride = 1
        var bestRMS: Float = -1
        var frames = 0
        var anything = false
        for buffer in buffers {
            guard let data = buffer.mData, buffer.mNumberChannels > 0 else { continue }
            let channels = Int(buffer.mNumberChannels)
            let count = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            guard count > 0 else { continue }
            let samples = UnsafePointer(data.assumingMemoryBound(to: Float.self))
            for c in 0..<channels {
                var rms: Float = 0
                vDSP_rmsqv(samples + c, vDSP_Stride(channels), &rms, vDSP_Length(count))
                if rms > 0 { anything = true }
                if rms > bestRMS {
                    bestRMS = rms
                    best = samples + c
                    bestStride = channels
                    frames = count
                }
            }
        }
        guard let best, frames > 0 else { return }
        if bestStride == 1 {
            onBlock(best, frames, rate, anything)
            return
        }
        guard frames <= mono.count else { return }
        mono.withUnsafeMutableBufferPointer { out in
            var one: Float = 1
            vDSP_vsmul(best, vDSP_Stride(bestStride), &one, out.baseAddress!, 1, vDSP_Length(frames))
            onBlock(out.baseAddress!, frames, rate, anything)
        }
    }

    /// The device's sample rate, nil when it does not say.
    static func nominalRate(_ device: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate > 0 else { return nil }
        return Double(rate)
    }

    /// Whether every input stream of the device gives 32-bit float samples,
    /// as Core Audio gives any device that mixes (all but a few in hog mode).
    static func inputIsFloat(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &streams) == noErr else { return false }
        for stream in streams {
            var format = AudioStreamBasicDescription()
            var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var formatAddress = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyVirtualFormat, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(stream, &formatAddress, 0, nil, &formatSize, &format) == noErr,
                  format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32
            else { return false }
        }
        return true
    }
}
#endif
