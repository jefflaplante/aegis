#if !os(watchOS)
import AegisDesign
import AVFoundation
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
