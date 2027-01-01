#if os(macOS)
import AegisDesign
import AppKit
import SwiftUI
import XCTest
@testable import AegisTraining

/// When AEGIS_SNAPSHOT_DIR names a directory, PNG files of the running
/// session as a phone shows it: running, and paused mid-rest; and of
/// Training home and the session in an iPad's two columns. The figure at
/// work is drawn by Metal and stays blank here.
@MainActor
final class SessionSnapshotTests: XCTestCase {
    func testRenderTheRunningSession() throws {
        let out = try directory()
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

    /// A routine's own screen: as it is, and on the narrowest phone with
    /// many sets for nearly every muscle and an exercise nothing is known of.
    func testRenderTheRoutineScreen() throws {
        let out = try directory()
        let store = try TrainingStore()
        try TrainingDemo.load(into: store)
        try write(
            RecoveryView(model: TrainingModel(store: store)).padding(14).background(Palette.void),
            size: CGSize(width: 375, height: 1500), to: out.appendingPathComponent("recovery.png"))
        let own = Exercise(name: "Rex's sled thing", equipment: .other)
        var long = Routine(id: "long", name: "Everything", rev: 1, items: [])
        let snapshot = try store.snapshot()
        long.items = (snapshot.exercises + [own]).map { RoutineItem(exerciseID: $0.id, sets: [SetTarget](repeating: SetTarget(reps: 8), count: 5)) }
        let demo = try XCTUnwrap(snapshot.routines.first)
        let full = try TrainingStore()
        try full.load(exercises: snapshot.exercises + [own], routines: [demo, long], sessions: snapshot.sessions, sets: snapshot.sets)
        let model = TrainingModel(store: full)
        for (name, id, width) in [("routine", demo.id, 390), ("routine-long", long.id, 375)] as [(String, String, CGFloat)] {
            try write(
                RoutineEditorView(model: model, routineID: id).padding(14).background(Palette.void),
                size: CGSize(width: width, height: 1100), to: out.appendingPathComponent("\(name).png"))
        }
    }

    /// An iPad on its side and upright, a margin of 14 points each way.
    func testRenderTwoColumns() throws {
        let out = try directory()
        for (name, size) in [("wide", CGSize(width: 1000, height: 760)), ("upright", CGSize(width: 720, height: 1000))] {
            let store = try TrainingStore()
            try TrainingDemo.load(into: store)
            let model = TrainingModel(store: store)
            func write(_ view: some View, _ screen: String) throws {
                try self.write(
                    view.environment(\.trainingColumns, true).padding(14).background(Palette.void),
                    size: size, to: out.appendingPathComponent("columns-\(name)-\(screen).png"))
            }
            XCTAssertTrue(TrainingColumns.fit(width: size.width - 28))
            try write(TrainingHomeView(model: model), "home")
            model.start(model.nextRoutine)
            try write(SessionView(model: model), "session")
            model.logSet()
            try write(SessionView(model: model), "session-logged")
            model.finish()
            try write(TrainingHomeView(model: model), "home-done")
        }
    }

    private func directory() throws -> URL {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render session snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        return out
    }

    private func write<Content: View>(_ view: Content, size: CGSize = CGSize(width: 390, height: 1500), to url: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
#endif
