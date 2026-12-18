#if os(macOS)
import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's own sound, as it goes to the speakers: a Core Audio process
/// tap on every process but this one (macOS 14.2 and later), read through
/// a private aggregate device that only this app sees. Nothing is muted
/// and nothing is recorded: each block goes to `onBlock` on the device's
/// I/O thread and is dropped.
///
/// The first start asks the user, once, to let Aegis capture the Mac's
/// audio (NSAudioCaptureUsageDescription). Refused, the tap delivers
/// silence, which the listener reads as "no signal".
@available(macOS 14.2, *)
final class SystemAudioTap {
    enum Failure: Error { case tap(OSStatus), device(OSStatus), format, start(OSStatus) }

    /// Interleaved samples, channel count, frames, sample rate.
    typealias Block = (UnsafePointer<Float>, Int, Int, Double) -> Void

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "aegis.ridgeline.system-audio", qos: .userInteractive)

    func start(_ onBlock: @escaping Block) throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess().map { [$0] } ?? [])
        description.name = "Aegis Ridgeline"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw Failure.tap(status) }
        tapID = tap

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aegis Ridgeline",
            kAudioAggregateDeviceUIDKey: "aegis.ridgeline.tap." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true],
            ],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard status == noErr else { stop(); throw Failure.device(status) }
        deviceID = device

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame > 0, format.mSampleRate > 0
        else { stop(); throw Failure.format }
        let rate = format.mSampleRate
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0

        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, queue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, let data = first.mData else { return }
            if interleaved {
                let channels = Int(max(1, first.mNumberChannels))
                let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                onBlock(data.assumingMemoryBound(to: Float.self), channels, frames, rate)
            } else {
                // One buffer a channel: the first is enough to follow the music.
                let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                onBlock(data.assumingMemoryBound(to: Float.self), 1, frames, rate)
            }
        }
        guard status == noErr, let proc else { stop(); throw Failure.start(status) }
        procID = proc
        status = AudioDeviceStart(deviceID, proc)
        guard status == noErr else { stop(); throw Failure.start(status) }
    }

    func stop() {
        if let procID, deviceID != kAudioObjectUnknown {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }

    /// Whether the user has let this app capture the Mac's audio (Privacy
    /// & Security > Screen & System Audio Recording).
    enum Permission { case allowed, denied, unknown }

    /// Asked of TCC, the privacy database, without prompting. macOS has no
    /// public call for this permission, so this uses TCC's own preflight
    /// (as Apple's tools do); where that is missing the answer is unknown.
    static func permission() -> Permission {
        guard let preflight = preflight else { return .unknown }
        switch preflight("kTCCServiceAudioCapture" as CFString, nil) {
        case 0: return .allowed
        case 1: return .denied
        default: return .unknown
        }
    }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private static let preflight: Preflight? = {
        guard let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW),
              let symbol = dlsym(tcc, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    /// This process as Core Audio knows it, to leave its own sounds out.
    private static func ownProcess() -> AudioObjectID? {
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
#endif
