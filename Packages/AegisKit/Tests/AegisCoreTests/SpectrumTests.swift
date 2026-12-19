import AegisCore
import XCTest

final class SpectrumTests: XCTestCase {
    func testBandsAreEvenInPitch() {
        let shape = SpectrumBands(count: 4, low: 100, high: 1600)
        let edges = shape.edges
        XCTAssertEqual(edges.count, 5)
        for (got, want) in zip(edges, [100.0, 200, 400, 800, 1600]) { XCTAssertEqual(got, want, accuracy: 1e-6) }
    }

    func testToneLightsItsOwnBand() {
        // 2048-point FFT at 44.1 kHz; a loud bin at 440 Hz.
        let binWidth = 44_100.0 / 2048
        var magnitudes = [Float](repeating: 0, count: 1024)
        magnitudes[Int((440 / binWidth).rounded())] = 0.5
        let shape = SpectrumBands(count: 16)
        let bands = shape.bands(magnitudes: magnitudes, binWidth: binWidth)
        let loudest = bands.indices.max { bands[$0] < bands[$1] }!
        let edges = shape.edges
        XCTAssertTrue(edges[loudest] <= 440 + binWidth && 440 - binWidth <= edges[loudest + 1])
        XCTAssertEqual(bands.filter { $0 > 0 }.count, 1)
    }

    func testLevelsClampToFloorAndCeiling() {
        let shape = SpectrumBands(floorDB: -60, ceilingDB: 0)
        XCTAssertEqual(shape.level(1), 1)
        XCTAssertEqual(shape.level(0.001), 0, accuracy: 1e-6) // -60 dB
        XCTAssertEqual(shape.level(0), 0)
        XCTAssertEqual(shape.level(.nan), 0)
        XCTAssertEqual(shape.level(0.0316), 0.5, accuracy: 0.01) // -30 dB
    }

    func testSmootherRisesFastFallsSlow() {
        var s = SpectrumSmoother(count: 1, attack: 0.5, release: 0.1)
        XCTAssertEqual(s.feed([1])[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual(s.feed([0])[0], 0.45, accuracy: 1e-6)
    }

    func testHistoryKeepsOldestFirst() {
        var h = SpectrumHistory(rows: 3, bands: 2)
        h.push([1, 1])
        h.push([2, 2])
        h.push([3, 3])
        h.push([4, 4])
        XCTAssertEqual(h.ordered(), [2, 2, 3, 3, 4, 4])
        XCTAssertEqual(h.newest, [4, 4])
        XCTAssertEqual(h.pushed, 4)
    }

    func testShaperFlattensASteadyFloorAndLiftsPeaks() {
        var shaper = SpectrumShaper(count: 32)
        let hum = [Float](repeating: 0.3, count: 32)
        var out: [Float] = []
        // A steady hum everywhere: the floor learns it and the line lies flat.
        for _ in 0..<3000 { out = shaper.shape(hum) }
        XCTAssertLessThan(out.max()!, 0.05)
        // A note on top of it stands up, its neighbours less, the far bands not at all.
        var note = hum
        note[16] = 0.9
        out = shaper.shape(note)
        XCTAssertGreaterThan(out[16], 0.5)
        XCTAssertLessThan(out[18], out[16])
        XCTAssertEqual(out[2], 0, accuracy: 0.01)
        XCTAssertTrue(out.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testAmplitudeDrag() {
        XCTAssertEqual(RidgelineTile.amplitude(from: 1, drag: 0), 1)
        XCTAssertGreaterThan(RidgelineTile.amplitude(from: 1, drag: -60), 1)
        XCTAssertLessThan(RidgelineTile.amplitude(from: 1, drag: 60), 1)
        XCTAssertEqual(RidgelineTile.amplitude(from: 1, drag: -10_000), RidgelineTile.amplitudeRange.upperBound)
        XCTAssertEqual(RidgelineTile.amplitude(from: 1, drag: 10_000), RidgelineTile.amplitudeRange.lowerBound)
    }
}

final class RidgelineTileTests: XCTestCase {
    func testRidgelineShowsOnlyWhenAddedOrPlaced() {
        XCTAssertFalse(HomeBoard.tiles(widgets: []).contains { $0.id == RidgelineTile.id })
        let added = HomeBoard.tiles(widgets: [], added: [RidgelineTile.id])
        XCTAssertEqual(added.last?.id, RidgelineTile.id)
        XCTAssertEqual(added.last?.builtIn, true)
        XCTAssertNil(added.last?.widget)
        // Placed on another page by the gateway: there without being added here.
        let placed = SurfaceWidget(id: RidgelineTile.id, slot: "home", page: "music", root: .null)
        let tile = HomeBoard.tiles(widgets: [placed]).first { $0.id == RidgelineTile.id }
        XCTAssertEqual(tile?.page, "music")
        XCTAssertNil(tile?.widget)
        // Closed while added: away.
        XCTAssertFalse(
            HomeBoard.tiles(widgets: [], dismissedBuiltIns: [RidgelineTile.id], added: [RidgelineTile.id])
                .contains { $0.id == RidgelineTile.id })
    }
}

final class RidgelineNowPlayingTests: XCTestCase {
    func testFindsTheNowPlayingTile() {
        XCTAssertTrue(RidgelineTile.isNowPlaying(id: "plugin.spot.now", title: "Now playing"))
        XCTAssertTrue(RidgelineTile.isNowPlaying(id: "plugin.other.now", title: "Playing"))
        XCTAssertTrue(RidgelineTile.isNowPlaying(id: "agent-tile", title: "Now Playing"))
        XCTAssertFalse(RidgelineTile.isNowPlaying(id: "plugin.spot.music", title: "Your music"))
        XCTAssertFalse(RidgelineTile.isNowPlaying(id: "now", title: "Weather"))
    }
}

final class NowPlayingTests: XCTestCase {
    private func widget(_ action: String) throws -> SurfaceWidget {
        let json = """
        {"id": "plugin.spot.now", "title": "Now playing", "root": {"type": "stack", "children": [
          {"type": "image", "media": "abc", "media_type": "image/png", "width": 112, "height": 112},
          {"type": "text", "style": "title", "value": "Paper Lanterns"},
          {"type": "text", "tone": "muted", "value": "Odalie Quince · Tin Roof Weather"},
          {"type": "action", "action_id": "\\(action)", "label": "x", "icon": "\\(action)", "plugin": {"tool": "transport", "args": {"action": "\\(action)"}}}
        ]}}
        """
        return try JSONDecoder().decode(SurfaceWidget.self, from: Data(json.utf8))
    }

    func testReadsAPlayingTrack() throws {
        let now = try XCTUnwrap(NowPlaying(try widget("pause")))
        XCTAssertEqual(now.title, "Paper Lanterns")
        XCTAssertEqual(now.subtitle, "Odalie Quince · Tin Roof Weather")
        XCTAssertEqual(now.cover?["media"]?.stringValue, "abc")
        XCTAssertEqual(now.toggleActionID, "pause")
        XCTAssertTrue(now.playing)
    }

    func testPausedIsNotPlaying() throws {
        let now = try XCTUnwrap(NowPlaying(try widget("play")))
        XCTAssertFalse(now.playing)
    }

    func testOtherTilesAreNothing() throws {
        let other = SurfaceWidget(id: "plugin.spot.music", title: "Your music", root: .object(["type": .string("text")]))
        XCTAssertNil(NowPlaying(other))
    }
}
