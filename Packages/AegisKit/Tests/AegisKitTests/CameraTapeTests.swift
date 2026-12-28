#if os(macOS)
@testable import AegisCore
import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import AegisKit

/// Recorded video against a gateway with test/scripts/fakenvr of Conduit
/// behind it, whose pictures carry their number of the minute (15 a second)
/// in ten fields at the bottom: AEGIS_FOOTAGE_GATEWAY=http://localhost:…
/// AEGIS_TEST_TOKEN=… AEGIS_FOOTAGE_CAMERA=…
final class CameraTapeTests: XCTestCase {
    @MainActor
    private final class Bench {
        let tape = CameraTape()
        let window: NSWindow
        private let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        private weak var item: AVPlayerItem?
        private var last: (number: Int, at: Double)?

        init() {
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: Screen(tape: tape))
            window.orderBack(nil)
        }

        struct Screen: View {
            @ObservedObject var tape: CameraTape
            var body: some View {
                ZStack { ForEach([tape.coming, tape.shown].compactMap { $0 }) { CameraVideoSurface(live: $0) } }
            }
        }

        /// How far the picture that is shown is from the time that is said,
        /// in seconds (the time is written five times a second). Nil while there is no new picture.
        func off() -> Double? {
            guard let now = tape.shown?.player.currentItem else { return nil }
            if now !== item {
                item?.remove(out)
                now.add(out)
                item = now
            }
            var shown = CMTime.zero
            let at = now.currentTime()
            guard let buffer = out.copyPixelBuffer(forItemTime: at, itemTimeForDisplay: &shown), tape.shown?.date != nil else { return nil }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
            guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var number = 0
            for bit in 0..<10 { number = number << 1 | (base[(h - h / 18) * row + (w * bit / 10 + w / 20) * 4 + 1] > 128 ? 1 : 0) }
            let said = tape.time.timeIntervalSince1970
            return (Double(number) / 15 - said.truncatingRemainder(dividingBy: 60)).remainder(dividingBy: 60)
        }

        /// Waits until `what`, and says how long it took.
        @discardableResult
        func wait(_ name: String, _ seconds: Double = 12, _ what: () -> Bool) async throws -> Double {
            let start = CACurrentMediaTime()
            while !what() {
                guard CACurrentMediaTime() - start < seconds else {
                    XCTFail("\(name): \(tape.phase) after \(seconds) s")
                    throw CancellationError()
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            return CACurrentMediaTime() - start
        }
    }

    /// How much is seen while a finger goes along the timeline for 3 s.
    @MainActor
    func testDraggingShowsPictures() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let gateway = env["AEGIS_FOOTAGE_GATEWAY"].flatMap(URL.init), let token = env["AEGIS_TEST_TOKEN"], let camera = env["AEGIS_FOOTAGE_CAMERA"] else {
            throw XCTSkip("Set AEGIS_FOOTAGE_GATEWAY to drag through recordings.")
        }
        let api = MediaAPI(endpoint: Endpoint(baseURL: gateway.absoluteString, useTailnet: false), token: token, session: .shared)
        let hub = CameraHub(), source = CameraTapeSource(hub: hub) { api }
        func drag(_ name: String, over length: TimeInterval, to end: Date, with tape: CameraTape) async throws {
            tape.prepare(source: source, camera: camera)
            var seen: [Date] = [], far: [Double] = []
            let start = CACurrentMediaTime()
            while case let part = (CACurrentMediaTime() - start) / 3, part < 1 {
                let date = end.addingTimeInterval(-length * part)
                tape.scrub(to: date, pictures: [], width: 640)
                if let still = tape.still {
                    if seen.last != still.date { seen.append(still.date) }
                    far.append(abs(still.date.timeIntervalSince(date)) / length)
                }
                try await Task.sleep(nanoseconds: 16_000_000)
            }
            let still = end.addingTimeInterval(-length), stopped = CACurrentMediaTime()
            tape.scrub(to: still, pictures: [], width: 640)
            while abs((tape.still?.date ?? .distantPast).timeIntervalSince(still)) > 2, CACurrentMediaTime() - stopped < 10 {
                try await Task.sleep(nanoseconds: 16_000_000)
            }
            print(String(
                format: "LOG %@: %.1f pictures/s, on average %.0f %% of the drag away, exact %.1f s after the stop", name,
                Double(seen.count) / 3, 100 * far.reduce(0, +) / Double(max(far.count, 1)), CACurrentMediaTime() - stopped))
            tape.stop()
        }
        let now = Date()
        try await drag("12 h, cold", over: 12 * 3600, to: now.addingTimeInterval(-3600), with: CameraTape())
        try await drag("10 min, cold", over: 600, to: now.addingTimeInterval(-3 * 3600), with: CameraTape())
        let tape = CameraTape(), began = CACurrentMediaTime()
        let range = DateInterval(start: now.addingTimeInterval(-13 * 3600), end: now.addingTimeInterval(-3600))
        await tape.loadStrip(source: source, camera: camera, range: range, step: 900, missing: [])
        print(String(format: "LOG strip of 12 h: %d pictures in %.1f s", tape.strip.count, CACurrentMediaTime() - began))
        XCTAssertGreaterThan(tape.strip.count, 45)
        try await drag("12 h, with the strip", over: 12 * 3600, to: now.addingTimeInterval(-3600), with: tape)
        XCTAssertGreaterThan(tape.strip.count, 45, "it is kept")
        try await drag("10 min, with the strip", over: 600, to: now.addingTimeInterval(-3 * 3600 - 700), with: tape)
    }

    @MainActor
    func testRecordedVideoIsThatOfTheTimeSaid() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let gateway = env["AEGIS_FOOTAGE_GATEWAY"].flatMap(URL.init), let token = env["AEGIS_TEST_TOKEN"], let camera = env["AEGIS_FOOTAGE_CAMERA"] else {
            throw XCTSkip("Set AEGIS_FOOTAGE_GATEWAY to play recordings.")
        }
        let api = MediaAPI(endpoint: Endpoint(baseURL: gateway.absoluteString, useTailnet: false), token: token, session: .shared)
        let hub = CameraHub(), bench = Bench(), tape = bench.tape
        let source = CameraTapeSource(hub: hub) { api }
        var report: [String] = []
        func check(_ name: String, _ took: Double, at asked: Date?, for seconds: Double = 2.5) async throws {
            var offs: [Double] = [], from = tape.time
            if let asked { XCTAssertEqual(tape.time.timeIntervalSince(asked), 0, accuracy: 1.2, name) }
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < seconds {
                if let off = bench.off() { offs.append(off) }
                XCTAssertGreaterThanOrEqual(tape.time.timeIntervalSince(from), -0.1, "\(name): the time goes back")
                from = tape.time
                try await Task.sleep(nanoseconds: 15_000_000)
            }
            let worst = offs.map(abs).max() ?? 99
            report.append(String(format: "%@: %.2f s, picture off by at most %.2f s (%d pictures)", name, took, worst, offs.count))
            XCTAssertLessThan(worst, 0.6, name)
        }
        let first = Date().addingTimeInterval(-400)
        tape.play(source: source, camera: camera, at: first)
        try await check("play", bench.wait("play") { tape.shown != nil }, at: first)
        var to = tape.time.addingTimeInterval(10)
        tape.go(to: to)
        try await check("+10 s", bench.wait("+10") { tape.phase == .playing }, at: to)
        to = tape.time.addingTimeInterval(-600)
        tape.go(to: to)
        XCTAssertNotNil(tape.shown, "the old picture stays")
        try await check("-10 min", bench.wait("-10 min") { tape.phase == .playing }, at: to)
        // A finger that goes along the timeline and stops.
        for step in 0..<20 {
            to = first.addingTimeInterval(Double(step) * -5)
            tape.scrub(to: to, pictures: [], width: 640)
            XCTAssertEqual(tape.time, to)
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let still = try await bench.wait("still") { abs((tape.still?.date ?? .distantPast).timeIntervalSince(to)) < 2 }
        report.append(String(format: "picture where the finger stops: %.2f s", still))
        XCTAssertEqual(tape.time, to)
        tape.release(source: source, camera: camera, play: true)
        XCTAssertNotNil(tape.still, "the still stays until the video is there")
        try await check("let go", bench.wait("let go") { tape.phase == .playing }, at: to)
        XCTAssertNil(tape.still)
        tape.toggleFast()
        try await bench.wait("2x", 9) { tape.shown?.player.rate == 2 }
        let before = tape.time
        try await check("2x", 0, at: nil, for: 5)
        XCTAssertGreaterThan(tape.time.timeIntervalSince(before), 7)
        tape.toggleFast()
        tape.toggle()
        try await bench.wait("pause") { tape.phase == .paused }
        let held = tape.time
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(tape.time.timeIntervalSince(held), 0, accuracy: 0.1)
        // Enlarged: the full size takes over while it plays on.
        tape.toggle()
        tape.want(high: true, enlarged: true)
        try await check("full size", bench.wait("full size") { tape.shown?.quality == "high" }, at: nil)
        tape.go(to: Date().addingTimeInterval(-2))
        try await bench.wait("too new") { tape.phase == .failed(.recent) }
        tape.stop()
        XCTAssertNil(tape.shown)
        let start = CACurrentMediaTime()
        let file = try await api.cameraClip(id: camera, from: first, to: first.addingTimeInterval(30), name: "Clip.mp4")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        report.append(String(format: "clip of 30 s: %.2f s", CACurrentMediaTime() - start))
        let clip = AVURLAsset(url: file), length = try await clip.load(.duration).seconds
        XCTAssertGreaterThanOrEqual(length, 29.8)
        XCTAssertLessThan(length, 37)
        let playable = try await clip.load(.isPlayable)
        XCTAssertTrue(playable)
        print(report.joined(separator: "\n"))
    }

    func testFailuresSayWhatToDo() {
        XCTAssertEqual(CameraFootageFailure(status: 404, retryAfter: false), .nothing)
        XCTAssertEqual(CameraFootageFailure(status: 425, retryAfter: false), .recent)
        XCTAssertEqual(CameraFootageFailure(status: 410, retryAfter: false), .ended)
        XCTAssertEqual(CameraFootageFailure(status: 503, retryAfter: true), .busy)
        XCTAssertEqual(CameraFootageFailure(CameraFailure.upstream), .other(CameraFailure.upstream.message))
    }

    @MainActor
    func testTheFileNameOfAClip() {
        XCTAssertTrue(CameraClipPanel.fileName("Side/Door: 1", Date(timeIntervalSince1970: 0)).hasPrefix("Side Door  1 19"))
        XCTAssertTrue(CameraClipPanel.fileName("../", Date()).hasPrefix("Camera 20"))
    }
}
#endif
