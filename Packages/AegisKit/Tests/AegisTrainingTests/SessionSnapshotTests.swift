#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AegisTraining

/// When AEGIS_SNAPSHOT_DIR names a directory, PNG files of the running
/// session as a phone shows it: running, and paused mid-rest.
@MainActor
final class SessionSnapshotTests: XCTestCase {
    func testRenderTheRunningSession() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render session snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat, Fixture.press, Fixture.curl, Fixture.pushdown],
            routines: [Routine(id: "r1", name: "Day one", rev: 1, items: [
                RoutineItem(exerciseID: Fixture.press.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 120),
                RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5), SetTarget(reps: 5)], restS: 180),
                RoutineItem(exerciseID: Fixture.curl.id, sets: [SetTarget(reps: 10), SetTarget(reps: 10)], restS: 60),
                RoutineItem(exerciseID: Fixture.pushdown.id, sets: [SetTarget(reps: 12)], restS: 60),
            ])],
            schedule: Schedule(rotation: ["r1"], rev: 1), sessions: [], sets: [])
        let model = TrainingModel(store: store)
        model.start(model.nextRoutine)
        model.logSet()
        model.logSet()
        model.logSet()
        try write(SessionView(model: model), to: out.appendingPathComponent("session-running.png"))
        model.pause()
        try write(SessionView(model: model), to: out.appendingPathComponent("session-paused.png"))
    }

    private func write<Content: View>(_ view: Content, to url: URL) throws {
        let size = CGSize(width: 390, height: 1500)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
#endif
