import Foundation

// The Ridgeline tile's numbers: what a spectrum of sound becomes before it
// is drawn, worked out here so it can be tested without a microphone or a
// GPU. The tile draws the last `SpectrumHistory.rows` spectra as stacked
// lines, the newest at the front, each hiding what is behind it.

/// Turns one FFT's magnitudes into `count` bands, spaced evenly in pitch
/// (on a log scale of frequency) from `low` to `high` hertz, each 0 to 1.
public struct SpectrumBands: Sendable {
    public let count: Int
    public let low: Double
    public let high: Double
    /// Decibels at or under which a band reads 0, and at or over which 1.
    public let floorDB: Double
    public let ceilingDB: Double

    public init(count: Int = 64, low: Double = 40, high: Double = 14_000, floorDB: Double = -72, ceilingDB: Double = -12) {
        self.count = max(1, count)
        self.low = max(1, low)
        self.high = max(low * 2, high)
        self.floorDB = floorDB
        self.ceilingDB = max(floorDB + 1, ceilingDB)
    }

    /// The edges of the bands, in hertz: `count + 1` of them.
    public var edges: [Double] {
        let ratio = high / low
        return (0...count).map { low * pow(ratio, Double($0) / Double(count)) }
    }

    /// `magnitudes` are an FFT's bins from 0 hertz up, each `binWidth`
    /// hertz wide, as amplitudes (not squared). A band takes the loudest
    /// bin it holds, or the nearest bin when it is narrower than one.
    public func bands(magnitudes: [Float], binWidth: Double) -> [Float] {
        guard !magnitudes.isEmpty, binWidth > 0 else { return Array(repeating: 0, count: count) }
        let edges = edges
        let last = magnitudes.count - 1
        var out = [Float](repeating: 0, count: count)
        for band in 0..<count {
            let from = Int((edges[band] / binWidth).rounded(.down))
            let to = Int((edges[band + 1] / binWidth).rounded(.up))
            let a = min(last, max(1, from))
            let b = min(last, max(a, to - 1))
            var peak: Float = 0
            for bin in a...b { peak = max(peak, magnitudes[bin]) }
            out[band] = level(peak)
        }
        return out
    }

    /// An amplitude as 0 to 1 between the floor and the ceiling.
    public func level(_ amplitude: Float) -> Float {
        guard amplitude > 0, amplitude.isFinite else { return 0 }
        let db = 20 * log10(Double(amplitude))
        return Float(min(1, max(0, (db - floorDB) / (ceilingDB - floorDB))))
    }
}

/// Eases bands from one spectrum to the next: quick to rise, slower to
/// fall, so a beat lands at once and fades instead of flickering.
public struct SpectrumSmoother: Sendable {
    public var attack: Float
    public var release: Float
    public private(set) var current: [Float]

    public init(count: Int, attack: Float = 0.6, release: Float = 0.18) {
        self.attack = attack
        self.release = release
        current = Array(repeating: 0, count: max(1, count))
    }

    @discardableResult
    public mutating func feed(_ bands: [Float]) -> [Float] {
        for i in current.indices {
            let target = i < bands.count ? bands[i] : 0
            let rate = target > current[i] ? attack : release
            current[i] += (target - current[i]) * rate
        }
        return current
    }
}

/// The last `rows` spectra, oldest first, kept in a ring so a new one
/// costs nothing but a copy of its bands.
public struct SpectrumHistory: Sendable {
    public let rows: Int
    public let bands: Int
    private var storage: [Float]
    /// The row the next spectrum is written to: the oldest.
    private var head = 0
    /// Spectra pushed since the start: it tells the renderer a new row came.
    public private(set) var pushed: UInt64 = 0

    public init(rows: Int = 40, bands: Int = 64) {
        self.rows = max(1, rows)
        self.bands = max(1, bands)
        storage = Array(repeating: 0, count: self.rows * self.bands)
    }

    public mutating func push(_ spectrum: [Float]) {
        let base = head * bands
        for i in 0..<bands { storage[base + i] = i < spectrum.count ? spectrum[i] : 0 }
        head = (head + 1) % rows
        pushed &+= 1
    }

    /// Every row, oldest first, one after another: `rows * bands` values.
    public func ordered() -> [Float] {
        var out = [Float]()
        out.reserveCapacity(storage.count)
        out.append(contentsOf: storage[(head * bands)...])
        out.append(contentsOf: storage[..<(head * bands)])
        return out
    }

    /// The newest spectrum.
    public var newest: [Float] {
        let row = (head - 1 + rows) % rows
        return Array(storage[(row * bands)..<((row + 1) * bands)])
    }
}

/// Shapes raw bands into what reads well as ridges: neighbouring bands
/// blended so a line is a few broad hills rather than a comb; each band's
/// own noise floor taken off so quiet parts lie flat; the result scaled by
/// a slowly moving loudness, so a quiet song and a loud one both fill the
/// height; and the peaks lifted over the rest (an exponent above 1).
public struct SpectrumShaper: Sendable {
    public let count: Int
    /// Raised to this power after scaling: 1 is linear, more makes peaks
    /// stand out from the rest.
    public var expansion: Float = 1.7
    /// How fast a band's floor follows the sound down and up, per spectrum.
    public var floorFall: Float = 0.15
    public var floorRise: Float = 0.003
    /// How fast the loudness follows a louder and a quieter passage.
    public var gainAttack: Float = 0.25
    public var gainRelease: Float = 0.008
    /// The loudness never counts as less than this, so a near-silent room
    /// is not blown up to full height.
    public var gainFloor: Float = 0.12

    private var floor: [Float]
    private var loudness: Float

    public init(count: Int) {
        self.count = max(1, count)
        floor = Array(repeating: 0, count: self.count)
        loudness = 0.3
    }

    public mutating func shape(_ bands: [Float]) -> [Float] {
        let n = count
        // Blend each band with two neighbours each side (1 2 3 2 1).
        let weights: [Float] = [1, 2, 3, 2, 1]
        var blended = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var sum: Float = 0, total: Float = 0
            for (k, w) in weights.enumerated() {
                let j = i + k - 2
                guard j >= 0, j < n else { continue }
                sum += (j < bands.count ? bands[j] : 0) * w
                total += w
            }
            blended[i] = total > 0 ? sum / total : 0
        }
        var out = [Float](repeating: 0, count: n)
        var peak: Float = 0
        for i in 0..<n {
            let x = blended[i]
            floor[i] += (x - floor[i]) * (x < floor[i] ? floorFall : floorRise)
            out[i] = max(0, x - floor[i] - 0.02)
            peak = max(peak, out[i])
        }
        loudness += (peak - loudness) * (peak > loudness ? gainAttack : gainRelease)
        let scale = 1 / max(gainFloor, loudness)
        for i in 0..<n { out[i] = min(1, pow(min(1, out[i] * scale), expansion)) }
        return out
    }
}

/// The tile itself.
public enum RidgelineTile {
    /// Its id on the home screen.
    public static let id = "ridgeline"
    /// Whether the lines also run along the bottom of the now-playing
    /// tile, on this device. On unless switched off.
    public static let nowPlayingKey = "aegis.ridgeline.nowplaying"
    /// A soft blur under the lines, for a sense of motion. On unless
    /// switched off.
    public static let blurKey = "aegis.ridgeline.blur"

    /// A music plugin's "Now playing" tile, which can carry the lines too:
    /// its id ends in ".now" (spot's `plugin.spot.now`) or it is titled
    /// Now playing.
    public static func isNowPlaying(id: String, title: String) -> Bool {
        (id.hasPrefix("plugin.") && id.hasSuffix(".now"))
            || title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Now playing") == .orderedSame
    }
    public static let title = "Ridgeline"
    /// The stored choice to listen to the room (per device).
    public static let listenKey = "aegis.ridgeline.listen"
    /// The stored input to listen to (a Core Audio device UID on the Mac);
    /// empty for the default input.
    public static let inputKey = "aegis.ridgeline.input"
    /// Whether the tile shows what it costs (CPU and GPU), per device.
    public static let statsKey = "aegis.ridgeline.stats"
    /// The stored amplitude, a multiple of the lines' standard height.
    public static let amplitudeKey = "aegis.ridgeline.amplitude"
    public static let amplitudeRange = 0.25...5.0
    /// Where the lines start: tall enough to look like the music.
    public static let defaultAmplitude = 2.5
    /// New rows a second: how fast the lines move back.
    public static let rowsPerSecond = 11.0
    /// Under this loudness (0 to 1, the loudest band of a spectrum) for
    /// `quietAfter` seconds, the input counts as quiet: the lines settle
    /// flat and drawing stops until sound comes back.
    public static let quietLevel: Float = 0.08
    public static let quietAfter: TimeInterval = 3

    /// The amplitude after a vertical drag of `dy` points (down positive)
    /// from `start`: 120 points up multiply it by e, within the range.
    public static func amplitude(from start: Double, drag dy: Double) -> Double {
        let value = start * exp(-dy / 120)
        return min(amplitudeRange.upperBound, max(amplitudeRange.lowerBound, value))
    }
}
