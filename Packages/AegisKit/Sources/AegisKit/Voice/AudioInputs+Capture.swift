#if os(macOS)
import AudioToolbox
import AVFoundation
import CoreAudio

// Which microphone Aegis opens on the Mac.
//
// Opening the microphone of AirPods (or any Bluetooth headset) moves them
// from their music profile to their call profile: whatever else is
// playing, a YouTube video, Music, drops to call quality and stutters
// while the profile changes. Wake listening recycles its session every
// 45 s and the Ridgeline restarts its input when it stalls, so each of
// them did that over and over. macOS makes AirPods the default input as
// soon as they connect, so "the default input" was the AirPods.
//
// So Aegis captures from a microphone that is not Bluetooth (the Mac's
// own first) and pins its engine to it, which also keeps it there when
// the default input changes under it. Listening that runs by itself (wake
// word, the Ridgeline on the default input) never opens a Bluetooth
// microphone; push-to-talk uses one only when the Mac has no other. The
// Ridgeline goes further and uses no engine at all: it reads the chosen
// device through Core Audio directly (DeviceInputCapture.swift), since an
// engine's input node is made on the default input before it is pinned.

extension AudioInputs {
    /// What the choice needs to know about an input device.
    struct Candidate: Equatable {
        let id: AudioDeviceID
        let transport: UInt32
    }

    /// Transports that never upset what plays: the Mac's own microphone
    /// and wired interfaces. Bluetooth is out; so are virtual and aggregate
    /// devices, which can wrap a Bluetooth microphone, and Continuity
    /// (an iPhone's microphone), which may come and go.
    static func isQuiet(_ transport: UInt32) -> Bool {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
             kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeThunderbolt,
             kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeHDMI,
             kAudioDeviceTransportTypeDisplayPort:
            return true
        default:
            return false
        }
    }

    static func isBluetooth(_ transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The input to capture from: the default input when it is quiet,
    /// else the Mac's own microphone, else another quiet input; nil when
    /// every input would disturb playback (or there is none).
    static func choose(defaultInput: Candidate?, inputs: [Candidate]) -> AudioDeviceID? {
        if let defaultInput, isQuiet(defaultInput.transport), inputs.contains(defaultInput) {
            return defaultInput.id
        }
        let quiet = inputs.filter { isQuiet($0.transport) }
        return (quiet.first { $0.transport == kAudioDeviceTransportTypeBuiltIn } ?? quiet.first)?.id
    }

    /// `choose` over the devices connected now.
    static func captureInput() -> AudioDeviceID? {
        let inputs = allDevices().filter { inputChannels($0) > 0 }.map { Candidate(id: $0, transport: transport($0)) }
        let current = defaultInput().map { Candidate(id: $0, transport: transport($0)) }
        return choose(defaultInput: current, inputs: inputs)
    }

    /// Whether the system's default input is a Bluetooth microphone.
    static func defaultIsBluetooth() -> Bool {
        defaultInput().map { isBluetooth(transport($0)) } ?? false
    }

    /// Binds an engine's input to one device. Call before reading the
    /// input's format or installing a tap.
    static func pin(_ input: AVAudioInputNode, to device: AudioDeviceID) -> Bool {
        guard let unit = input.audioUnit else { return false }
        var device = device
        return AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }

    static func transport(_ device: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }
}
#endif
