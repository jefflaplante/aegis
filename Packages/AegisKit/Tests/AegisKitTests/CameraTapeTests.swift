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
        let (file, _) = try await api.cameraClip(id: camera, from: first, to: first.addingTimeInterval(30), name: "Clip.mp4")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        report.append(String(format: "clip of 30 s: %.2f s", CACurrentMediaTime() - start))
        let clip = AVURLAsset(url: file), length = try await clip.load(.duration).seconds
        XCTAssertGreaterThanOrEqual(length, 29.8)
        XCTAssertLessThan(length, 37)
        let playable = try await clip.load(.isPlayable)
        XCTAssertTrue(playable)
        print(report.joined(separator: "\n"))
    }

    /// The time of the minute written in a picture, in seconds.
    private static func number(_ image: CGImage) throws -> Double {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var number = 0
        for bit in 0..<10 { number = number << 1 | (bytes[(h - h / 18) * w + w * bit / 10 + w / 20] > 128 ? 1 : 0) }
        return Double(number) / 15
    }

    /// Ten seconds of made-up video, cut to three, with no camera system.
    @MainActor
    func testAClipIsCutToItsRange() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Clip.mp4")
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let picture = try XCTUnwrap(buffer)
        for frame in 0..<100 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(frames.append(picture, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 100, timescale: 10))
        await writer.finishWriting()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let url = await CameraClipSaver.trimmed(file, start: start, to: DateInterval(start: start.addingTimeInterval(4), duration: 3))
        XCTAssertEqual(url, file)
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.15)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Clip.mp4"])
    }

    /// A saved clip begins and ends where it was chosen, and the chosen part
    /// plays over and over.
    @MainActor
    func testAClipIsWhatWasChosen() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let gateway = env["AEGIS_FOOTAGE_GATEWAY"].flatMap(URL.init), let token = env["AEGIS_TEST_TOKEN"], let camera = env["AEGIS_FOOTAGE_CAMERA"]
        else { throw XCTSkip("Set AEGIS_FOOTAGE_GATEWAY, AEGIS_TEST_TOKEN and AEGIS_FOOTAGE_CAMERA.") }
        let api = MediaAPI(endpoint: Endpoint(baseURL: gateway.absoluteString, useTailnet: false), token: token, session: .shared)
        let base = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 300).rounded())
        for (offset, length) in [(0.0, 30.0), (1.4, 12), (2.7, 5), (33.3, 2), (0.5, 90)] {
            let range = DateInterval(start: base.addingTimeInterval(offset), duration: length)
            let (file, start) = try await api.cameraClip(id: camera, from: range.start, to: range.end, name: "Clip.mp4")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let early = range.start.timeIntervalSince(try XCTUnwrap(start))
            let url = await CameraClipSaver.trimmed(file, start: start, to: range)
            let asset = AVURLAsset(url: url), long = try await asset.load(.duration).seconds
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = CMTime.zero
            generator.requestedTimeToleranceAfter = CMTime.zero
            func off(_ at: Double) async throws -> Double {
                let image = try await generator.image(at: CMTime(seconds: at, preferredTimescale: 90000)).image
                let said = range.start.timeIntervalSince1970 + at
                return (try Self.number(image) - said.truncatingRemainder(dividingBy: 60)).remainder(dividingBy: 60)
            }
            let first = try await off(0), last = try await off(length - 0.15)
            print(String(format: "LOG clip %.1f s: came %.2f s early; saved %.2f s, first picture off by %.2f s, last by %.2f s", length, early, long, first, last))
            XCTAssertEqual(long, length, accuracy: 0.15)
            XCTAssertEqual(first, 0, accuracy: 0.15)
            XCTAssertEqual(last, 0, accuracy: 0.15)
        }
        let bench = Bench(), tape = bench.tape, chosen = DateInterval(start: base.addingTimeInterval(7), duration: 3)
        let hub = CameraHub()
        tape.play(source: CameraTapeSource(hub: hub) { api }, camera: camera, at: chosen.start, paused: true)
        try await bench.wait("paused") { tape.phase == .paused }
        tape.loop = chosen
        tape.play(from: chosen.start)
        try await bench.wait("plays") { tape.phase == .playing }
        var rounds = 0, before = tape.time, waits = 0.0
        let begin = CACurrentMediaTime()
        while CACurrentMediaTime() - begin < 11 {
            let time = tape.time
            if time < before { rounds += 1 }
            if tape.phase != .playing { waits += 0.02 }
            XCTAssertGreaterThan(time.timeIntervalSince(chosen.start), -0.3)
            XCTAssertLessThan(time.timeIntervalSince(chosen.end), 0.3)
            before = time
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        print(String(format: "LOG loop of 3 s: %d rounds in 11 s, %.1f s of them waiting", rounds, waits))
        XCTAssertGreaterThanOrEqual(rounds, 2)
        tape.stop()
        XCTAssertNil(tape.loop)
    }

    func testFailuresSayWhatToDo() {
        XCTAssertEqual(CameraFootageFailure(status: 404, retryAfter: false), .nothing)
        XCTAssertEqual(CameraFootageFailure(status: 425, retryAfter: false), .recent)
        XCTAssertEqual(CameraFootageFailure(status: 410, retryAfter: false), .ended)
        XCTAssertEqual(CameraFootageFailure(status: 503, retryAfter: true), .busy)
        XCTAssertEqual(CameraFootageFailure(CameraFailure.upstream), .other(CameraFailure.upstream.message))
    }

    /// Into the file that was chosen, whether it is there already or not.
    @MainActor
    func testAClipIsWrittenOverAnotherFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let from = folder.appendingPathComponent("a"), to = folder.appendingPathComponent("b")
        try Data("short".utf8).write(to: from)
        try CameraClipSaver.write(from, to: to)
        try Data("something longer".utf8).write(to: to)
        try CameraClipSaver.write(from, to: to)
        XCTAssertEqual(try Data(contentsOf: to), Data("short".utf8))
        XCTAssertThrowsError(try CameraClipSaver.write(from, to: folder.appendingPathComponent("none/b")))
    }

    /// The sandboxed app gets a save panel only with this. The tests are not
    /// sandboxed and would not notice.
    func testTheMacAppMayWriteWhatIsChosen() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../project.yml")
        XCTAssertTrue(try String(contentsOf: project, encoding: .utf8).contains("com.apple.security.files.user-selected.read-write: true"))
    }

    @MainActor
    func testTheFileNameOfAClip() {
        XCTAssertTrue(CameraClipSaver.fileName("Side/Door: 1", Date(timeIntervalSince1970: 0)).hasPrefix("Side Door  1 19"))
        XCTAssertTrue(CameraClipSaver.fileName("../", Date()).hasPrefix("Camera 20"))
    }
}
#endif
