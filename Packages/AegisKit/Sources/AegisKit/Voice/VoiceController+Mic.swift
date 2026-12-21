import AVFoundation
import Foundation
#if os(macOS)
import CoreAudio
#endif

// The microphone for push-to-talk and the wake word.
//
// On the Mac it is read through Core Audio directly, one device and
// nothing else (DeviceInputCapture.swift), never through AVAudioEngine.
// An engine's input node is made on the system's default input before it
// can be pointed elsewhere, and with AirPods connected the default input
// is their microphone: making it (even only to remove a tap from it) moves
// them to their call profile and drops whatever plays through them to
// call quality. The wake word recycles its session every 45 s, so it did
// that over and over. Now the AirPods are opened only by push-to-talk, and
// only when the Mac has no other microphone.
//
// On the iPhone it is the audio session and a fresh engine, as before.

extension VoiceController {
    /// Gets the microphone ready and returns the format of the buffers
    /// `startMic` will deliver. `passive` listening (the wake word) never
    /// opens a Bluetooth microphone.
    @discardableResult
    func openMic(passive: Bool = false) throws -> AVAudioFormat {
        stopMic()
        #if os(macOS)
        let device: AudioDeviceID
        if let quiet = AudioInputs.captureInput() {
            device = quiet
        } else if passive {
            throw AudioInputs.defaultIsBluetooth() ? VoiceError.bluetoothMicOnly : VoiceError.noMicrophone
        } else if let only = AudioInputs.defaultInput() {
            // Push-to-talk, and the Mac has no microphone but this one.
            device = only
        } else {
            throw VoiceError.noMicrophone
        }
        guard AudioInputs.inputChannels(device) > 0, DeviceInputCapture.inputIsFloat(device),
              let rate = DeviceInputCapture.nominalRate(device),
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
        else { throw VoiceError.noMicrophone }
        micDevice = device
        micFormat = format
        return format
        #else
        let (_, format) = try freshInput()
        micFormat = format
        return format
        #endif
    }

    /// Starts delivering what the microphone `openMic` chose hears, block
    /// by block, on an audio thread.
    func startMic(_ onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        guard let format = micFormat else { throw VoiceError.noMicrophone }
        #if os(macOS)
        guard micDevice != 0 else { throw VoiceError.noMicrophone }
        let capture = DeviceInputCapture(device: micDevice)
        do {
            try capture.start { samples, frames, _, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                      let out = buffer.floatChannelData?[0] else { return }
                buffer.frameLength = AVAudioFrameCount(frames)
                out.update(from: samples, count: frames)
                onBuffer(buffer)
            }
        } catch {
            throw VoiceError.noMicrophone
        }
        micCapture = capture
        #else
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in onBuffer(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        #endif
    }

    /// Stops the microphone; nothing happens when it is not running.
    func stopMic() {
        #if os(macOS)
        micCapture?.stop()
        micCapture = nil
        #else
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        #endif
    }

    /// The microphone's sample rate changed while it ran (Mac): the
    /// buffers are labelled with the old one, so start again.
    var micChanged: Bool {
        #if os(macOS)
        return micCapture?.changed == true
        #else
        return false
        #endif
    }
}
