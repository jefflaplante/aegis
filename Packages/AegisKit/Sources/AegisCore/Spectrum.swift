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

/// What the tile draws when it is not listening: drifting peaks shaped like
/// music (a low thump, a busy middle, a thin top), with no sound behind
/// them. The same `time` always gives the same bands.
public enum SyntheticSpectrum {
    /// `energy` 0 to 1: how lively it looks. Near 0 the lines lie almost
    /// flat and only breathe.
    public static func bands(count: Int, time: Double, energy: Double = 1) -> [Float] {
        let count = max(1, count)
        let beat = pow(max(0, cos(time * .pi * 2 * 2.0)), 6) // two pulses a second
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let x = Double(i) / Double(max(1, count - 1))
            // Peaks that wander at their own speeds.
            var v = 0.0
            v += 0.55 * bump(x, at: 0.08 + 0.02 * sin(time * 0.7), width: 0.05) * (0.45 + 0.55 * beat)
            v += 0.40 * bump(x, at: 0.30 + 0.08 * sin(time * 0.43 + 1), width: 0.07)
            v += 0.35 * bump(x, at: 0.52 + 0.10 * sin(time * 0.31 + 2), width: 0.06)
            v += 0.25 * bump(x, at: 0.72 + 0.06 * sin(time * 0.57 + 4), width: 0.05)
            // Texture: a few fast ripples so no two rows match.
            v += 0.08 * (sin(x * 61 + time * 5.3) * sin(x * 23 - time * 3.1) + 1)
            // Less up top, as in most music.
            v *= 1 - 0.55 * x
            out[i] = Float(min(1, max(0, v * (0.12 + 0.88 * energy))))
        }
        return out
    }

    private static func bump(_ x: Double, at centre: Double, width: Double) -> Double {
        let d = (x - centre) / width
        return exp(-d * d)
    }
}

/// The tile itself.
public enum RidgelineTile {
    /// Its id on the home screen.
    public static let id = "ridgeline"
    public static let title = "Ridgeline"
    /// The stored choice to listen to the room (per device).
    public static let listenKey = "aegis.ridgeline.listen"
    /// The stored input to listen to (a Core Audio device UID on the Mac);
    /// empty for the default input.
    public static let inputKey = "aegis.ridgeline.input"
    /// New spectra a second: how fast the lines move back.
    public static let rowsPerSecond = 16.0
    /// Under this loudness (0 to 1, the loudest band of a spectrum) for
    /// `quietAfter` seconds, the room counts as quiet and the tile drifts.
    public static let quietLevel: Float = 0.08
    public static let quietAfter: TimeInterval = 4
}
