import CoreGraphics
import ImageIO
import simd
import UniformTypeIdentifiers
import XCTest
@testable import AegisAnatomy
#if canImport(Metal)
import Metal
#endif

final class ExerciseGuideTests: XCTestCase {
    private func guide() throws -> ExerciseGuide { try XCTUnwrap(ExerciseGuide.shared, "Data/exercises.guide was not found") }

    func testEveryExerciseIsThereWithMusclesTheFigureHas() throws {
        let guide = try guide()
        XCTAssertEqual(guide.moves.count, 148)
        XCTAssertEqual(Set(guide.moves.map(\.key)).count, 148)
        for move in guide.moves {
            XCTAssertEqual(move.key, ExerciseGuide.key(move.name))
            XCTAssertFalse(move.main.isEmpty, move.name)
            for area in move.main + move.also {
                XCTAssertFalse(guide.figure.numbers(of: area).isEmpty, "\(move.name): \(area)")
            }
            let work = FigureWork(move)
            XCTAssertGreaterThan(guide.side(for: work).lit(work).size, 0, "\(move.name) lights nothing on either side")
        }
    }

    /// Unpacks all of them: a figure that is whole, and that moves no
    /// joint further in a fiftieth of a second than an arm can.
    func testEveryMovementIsSound() throws {
        let guide = try guide()
        for move in guide.moves {
            let motion = try FigureMotion(move, in: guide)
            var before: [simd_float4x4]?
            var worst: Float = 0
            for step in 0...Int(move.secs * 50) {
                let pose = motion.pose(at: Double(step) / 50)
                XCTAssertEqual(pose.parts.count, motion.parts.count)
                for m in pose.bones + pose.parts {
                    for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] {
                        guard c.x.isFinite, c.y.isFinite, c.z.isFinite, abs(c.x) < 20, abs(c.y) < 20, abs(c.z) < 20 else {
                            return XCTFail("\(move.name) at \(step)")
                        }
                    }
                }
                if let before {
                    for (a, b) in zip(before, pose.bones) {
                        worst = max(worst, simd_distance(a * SIMD4(0, 1, 0, 1), b * SIMD4(0, 1, 0, 1)))
                    }
                }
                before = pose.bones
            }
            XCTAssertLessThan(worst, 0.35, "\(move.name) jumps")
        }
    }

    // MARK: Which drawing

    func testAnExerciseFindsItsDrawing() throws {
        let guide = try guide()
        func name(_ name: String, _ equipment: String, _ ref: String? = nil) -> String? {
            guide.move(name: name, equipment: equipment, sourceRef: ref)?.name
        }
        XCTAssertEqual(name("Bench Press", "barbell"), "Bench Press")
        XCTAssertEqual(name("bench press", "other"), "Bench Press")
        XCTAssertEqual(name("Bench Press", "dumbbell"), "Dumbbell Bench Press")
        XCTAssertEqual(name("Barbell Back Squats", "barbell"), "Back Squat")
        XCTAssertEqual(name("RDL", "barbell"), "Romanian Deadlift")
        XCTAssertEqual(name("Lat Pulldown", "machine"), "Lat Pulldown")
        XCTAssertEqual(name("Squat", "bodyweight"), "Bodyweight Squat")
        XCTAssertEqual(name("My heavy one", "barbell", "catalog:Bench Press"), "Bench Press")
        XCTAssertEqual(name("My heavy one", "barbell", "catalog:benchpress"), "Bench Press")
        // Done otherwise, or not known: no drawing, never a wrong one.
        XCTAssertNil(name("Deadlift", "bodyweight"))
        XCTAssertNil(name("My heavy one", "barbell"))
        XCTAssertNil(name("", "other"))
    }

    func testTheSideIsTheOneThatShowsTheWork() throws {
        let guide = try guide()
        func side(_ name: String, _ equipment: String) throws -> FigureSide.Name {
            guide.side(for: FigureWork(try XCTUnwrap(guide.move(name: name, equipment: equipment)))).name
        }
        XCTAssertEqual(try side("Bench Press", "barbell"), .front)
        XCTAssertEqual(try side("Barbell Row", "barbell"), .back)
        XCTAssertEqual(try side("Romanian Deadlift", "barbell"), .back)
    }

    func testAWindowStaysOnTheBody() throws {
        let guide = try guide()
        let whole = FigureSide.Window.whole
        for move in guide.moves {
            let work = FigureWork(move), side = guide.side(for: work)
            let window = side.window(for: work, height: 0.307)
            XCTAssertGreaterThanOrEqual(window.top, whole.top, move.name)
            XCTAssertLessThanOrEqual(window.top + window.height, whole.top + whole.height + 1e-9, move.name)
        }
    }

    func testACloseUpHoldsTheWholeMuscle() throws {
        let guide = try guide()
        let areas = Set(guide.moves.flatMap { $0.main + $0.also })
        for area in areas.sorted() {
            let work = FigureWork(main: [area], also: []), side = guide.side(for: work)
            let window = side.closeUp(of: work), middle = side.lit(work).middle
            XCTAssertLessThan(window.height, 0.5, area)
            XCTAssertGreaterThan(middle, window.top, area)
            XCTAssertLessThan(middle, window.top + window.height, area)
            let image = try XCTUnwrap(side.image(work, window: window, pixels: CGSize(width: 204, height: 204), scale: 3), area)
            keep(image, "close-\(area)")
            // All of it is in the square: as much as in the whole drawing.
            // The lines of the rest of the body are bright too, so what the
            // same drawing has with nothing lit is taken off.
            func muscle(_ window: FigureSide.Window, _ pixels: CGFloat) throws -> Double {
                let size = CGSize(width: pixels, height: pixels), none = FigureWork(main: [String](), also: [String]())
                let on = try XCTUnwrap(side.image(work, window: window, pixels: size, scale: 3))
                let off = try XCTUnwrap(side.image(none, window: window, pixels: size, scale: 3))
                return (try lit(on) - lit(off)) * window.height * window.height
            }
            let share = try muscle(window, 408) / muscle(.whole, 1200)
            XCTAssertEqual(share, 1, accuracy: 0.1, area)
            XCTAssertGreaterThan(try lit(image), 0.03, area)
        }
    }

    func testAMainMuscleIsNotAlsoOneBesideIt() {
        let work = FigureWork(main: ["chest"], also: ["chest", "triceps"])
        XCTAssertEqual(work.also, ["triceps"])
    }

    // MARK: Drawing

    /// How much of a picture is brighter than its ground.
    private func lit(_ image: CGImage) throws -> Double {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Double(stride(from: 1, to: bytes.count, by: 4).filter { bytes[$0] > 100 }.count) / Double(w * h)
    }

    /// With AEGIS_SNAPSHOT_DIR set, to be looked at.
    private func keep(_ image: CGImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png") as CFURL
        guard let out = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, nil)
        CGImageDestinationFinalize(out)
    }

    func testTheBodyIsDrawn() throws {
        let guide = try guide()
        let work = FigureWork(try XCTUnwrap(guide.move(name: "Bench Press", equipment: "barbell")))
        for side in [guide.front, guide.back] {
            let image = try XCTUnwrap(side.image(work, window: .whole, pixels: CGSize(width: 528, height: 984), scale: 3))
            XCTAssertEqual([image.width, image.height], [528, 984])
            let part = try lit(image)
            XCTAssertTrue(part > 0.01 && part < 0.5, "\(part)")
            keep(image, "body-\(side.name.rawValue)")
        }
        let tile = try XCTUnwrap(guide.front.image(
            work, window: guide.front.window(for: work, height: 0.307), pixels: CGSize(width: 138, height: 138), scale: 3))
        XCTAssertGreaterThan(try lit(tile), 0.1)
        keep(tile, "body-tile")
    }

    /// More sets, brighter: the same muscle at four strengths.
    func testAMuscleIsBrighterTheMoreIsDoneForIt() throws {
        let guide = try guide()
        func light(_ chest: Double, focus: Bool) throws -> Double {
            let work = FigureWork(focus: focus ? ["chest": chest, "quads": 10] : ["quads": 10], accessory: focus ? [:] : ["chest": chest])
            let window = FigureSide.Window(top: 0.2, height: 0.12)
            let image = try XCTUnwrap(guide.front.image(work, window: window, pixels: CGSize(width: 90, height: 90), scale: 3))
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            return data.reduce(0) { $0 + Double($1) } / Double(data.count)
        }
        for focus in [true, false] {
            let lights = try [0, 1, 5, 10].map { try light($0, focus: focus) }
            for (less, more) in zip(lights, lights.dropFirst()) { XCTAssertGreaterThan(more, less + 1, "\(lights)") }
        }
        let routine = FigureWork(
            focus: ["lats": 12, "mid_back": 9, "biceps": 3], accessory: ["biceps": 12, "rear_delts": 12, "forearms": 15, "lower_back": 2])
        for side in [guide.front, guide.back] {
            keep(try XCTUnwrap(side.image(routine, window: .whole, pixels: CGSize(width: 528, height: 984), scale: 3)), "routine-\(side.name.rawValue)")
        }
    }

    #if canImport(Metal)
    /// The moving figure on the real graphics chip, without a window.
    @MainActor
    func testTheFigureIsDrawn() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal here") }
        let engine = try await FigureEngine.shared.value
        let names = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] == nil
            ? ["Bench Press", "Back Squat"] : engine.guide.moves.map(\.name)
        for name in names {
            let move = try XCTUnwrap(engine.guide.moves.first { $0.name == name })
            let scene = try FigureScene(engine, try engine.motion(move))
            scene.time = 0.3 * move.secs
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: FigureEngine.color, width: 720, height: 640, mipmapped: false)
            d.usage = [.renderTarget]
            d.storageMode = .shared
            let target = try XCTUnwrap(engine.device.makeTexture(descriptor: d))
            let drawn = expectation(description: name)
            XCTAssertTrue(scene.draw(into: target, points: SIMD2(360, 320), done: { drawn.fulfill() }))
            await fulfillment(of: [drawn], timeout: 20)
            var bytes = [UInt8](repeating: 0, count: 720 * 640 * 4)
            target.getBytes(&bytes, bytesPerRow: 720 * 4, from: MTLRegionMake2D(0, 0, 720, 640), mipmapLevel: 0)
            let image = try XCTUnwrap(CGImage(
                width: 720, height: 640, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 720 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)), decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let part = try lit(image)
            XCTAssertTrue(part > 0.01 && part < 0.6, "\(name): \(part)")
            keep(image, "move-\(move.key)")
        }
    }
    #endif
}
