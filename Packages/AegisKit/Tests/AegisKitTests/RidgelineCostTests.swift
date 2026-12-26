#if !os(watchOS)
import AegisCore
import AegisDesign
import AVFoundation
#if os(macOS)
@testable import AegisScene
import CoreAudio
#endif
import XCTest
@testable import AegisKit

final class RidgelineCostTests: XCTestCase {
    /// What listening costs the audio thread: a second of stereo music-like
    /// sound in 1024-frame blocks at 48 kHz, as an interface delivers it.
    /// Printed for docs/performance.md; the bound only catches a change
    /// that makes it many times dearer.
    func testCostOfListening() throws {
        let meter = RidgelineMeter()
        let listener = try XCTUnwrap(RoomSpectrumListener(meter: meter))
        let rate = 48_000.0, block = 1024
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)))
        buffer.frameLength = AVAudioFrameCount(block)
        var phase = 0.0
        func fill() {
            for c in 0..<2 {
                let out = buffer.floatChannelData![c]
                for i in 0..<block {
                    let t = (phase + Double(i)) / rate
                    out[i] = Float(0.3 * sin(2 * .pi * 110 * t) + 0.2 * sin(2 * .pi * 440 * t) + 0.1 * sin(2 * .pi * 2500 * t))
                }
            }
            phase += Double(block)
        }
        let seconds = 10
        let blocks = Int(rate) * seconds / block
        _ = meter.take()
        let started = RidgelineMeter.threadCPUMs()
        for _ in 0..<blocks {
            fill()
            listener.take(buffer, sampleRate: rate)
        }
        let total = RidgelineMeter.threadCPUMs() - started
        let r = meter.take()
        let perSpectrum = r.spectra > 0 ? r.analysisMs / Double(r.spectra) : 0
        // The test's own sine filling is included in `total`; the tap's
        // whole cost is below it.
        print(String(format: "ridgeline listening: %d spectra in %d s, %.3f ms each (%.2f%% of a core); whole tap at most %.2f%%",
                     r.spectra, seconds, perSpectrum, r.analysisMs / Double(seconds) / 10, total / Double(seconds) / 10))
        XCTAssertGreaterThan(r.spectra, 20 * seconds)
        XCTAssertLessThan(perSpectrum, 2)
    }
}
#endif

#if os(macOS)
final class RidgelineSystemSoundTests: XCTestCase {
    /// Interleaved stereo (the system tap's form) reaches the spectrum.
    func testInterleavedBlocksMakeSpectra() throws {
        let listener = try XCTUnwrap(RoomSpectrumListener(deviceUID: RoomSpectrumListener.systemOutput))
        let rate = 48_000.0, frames = 512
        var block = [Float](repeating: 0, count: frames * 2)
        var n = 0
        for _ in 0..<200 {
            for i in 0..<frames {
                let v = Float(0.5 * sin(2 * .pi * 220 * Double(n + i) / rate))
                block[2 * i] = v
                block[2 * i + 1] = v
            }
            n += frames
            block.withUnsafeBufferPointer {
                listener.take(interleaved: $0.baseAddress!, channels: 2, frames: frames, sampleRate: rate)
            }
        }
        let spectrum = try XCTUnwrap(listener.drain())
        XCTAssertEqual(spectrum.count, SpectrumBands().count)
        XCTAssertGreaterThan(spectrum.max() ?? 0, 0)
    }
}
#endif

#if os(macOS)
final class RidgelineSystemSoundPlayingTests: XCTestCase {
    /// Asking Core Audio who is playing answers without a prompt or a crash.
    func testOthersPlayingAnswers() throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("needs macOS 14.2") }
        _ = SystemAudioTap.othersPlaying()
    }
}
#endif

final class RidgelineStallTests: XCTestCase {
    /// A listener that is not running never counts as stalled.
    func testNotRunningIsNotStalled() throws {
        let listener = try XCTUnwrap(RoomSpectrumListener(deviceUID: ""))
        XCTAssertFalse(listener.stalled(after: 0))
    }
}

final class RidgelineFailureTests: XCTestCase {
    /// Only a refusal that lasts stops the hub; the rest are tried again,
    /// so a busy device or AirPods as the only microphone never turns
    /// listening off.
    func testOnlyLastingFailuresStopListening() {
        XCTAssertTrue(RoomSpectrumListener.isLasting(RoomSpectrumListener.Failure.denied))
        XCTAssertTrue(RoomSpectrumListener.isLasting(RoomSpectrumListener.Failure.unsupported))
        for passing: Error in [
            RoomSpectrumListener.Failure.bluetoothOnly, RoomSpectrumListener.Failure.deviceGone,
            RoomSpectrumListener.Failure.noInput, NSError(domain: NSOSStatusErrorDomain, code: -10868),
        ] {
            XCTAssertFalse(RoomSpectrumListener.isLasting(passing), "\(passing)")
        }
    }
}

#if os(macOS)
final class RidgelineDeviceInputTests: XCTestCase {
    /// A device that is not there is not taken for a float input, and a
    /// capture on it fails to start rather than crashing.
    func testMissingDeviceDoesNotStart() {
        let missing = AudioDeviceID(0xDEAD_BEEF)
        XCTAssertFalse(DeviceInputCapture.inputIsFloat(missing))
        let capture = DeviceInputCapture(device: missing)
        XCTAssertThrowsError(try capture.start { _, _, _, _ in })
        capture.stop()
    }
}
#endif
