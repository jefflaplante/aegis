import CoreGraphics
import Foundation

/// How every standard exercise is done and what it works: a figure that
/// moves, and the front and back of a body to light muscles on. All of it
/// is one file in the app (scripts/exercise-guide/pack.py writes it); the
/// index is read at first use, the figure and a movement when they are
/// shown.
public final class ExerciseGuide: @unchecked Sendable {
    /// One exercise's drawing.
    public struct Move: Decodable, Equatable, Identifiable, Sendable {
        public var id: String { key }
        /// The name in lower case, letters and digits only (reps' NameKey).
        public let key: String
        public let name: String
        public let equipment: String
        public let aliases: [String]
        /// What it is done for, and what works beside it.
        public let main: [String]
        public let also: [String]
        /// Where it is seen from: a turn and a height, in radians.
        let turn: Float
        let tilt: Float
        /// What must be in view, in metres, and its middle.
        let size: [Float]
        let mid: [Float]
        /// One repetition.
        public let secs: Double
        let frames: Int
        let detail: [Int]
        let rows: [Int]
    }

    struct Index: Decodable {
        let figure: Figure.Index
        let front: FigureSide.Source
        let back: FigureSide.Source
        let lifts: [Move]
    }

    enum Failure: Error { case notAGuide, damaged, noMetal }

    /// The app's own. Nil in an app that ships without the file: then no
    /// drawing is offered anywhere.
    public static let shared: ExerciseGuide? = location.flatMap { try? ExerciseGuide(contentsOf: $0) }

    private static var location: URL? {
        if let url = Bundle.main.url(forResource: "exercises", withExtension: "guide") { return url }
        #if DEBUG
        // The package's tests: the file is a resource of the apps alone,
        // or their widgets would each carry a copy.
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        url.appendPathComponent("Data/exercises.guide")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }

    public let moves: [Move]
    public let front: FigureSide
    public let back: FigureSide
    let figure: Figure.Index
    private let file: Data
    private let start: Int
    private let byName: [String: Move]
    private let byAlias: [String: Move]
    private let byWords: [String: Move]

    public init(contentsOf url: URL) throws {
        file = try Data(contentsOf: url, options: .mappedIfSafe)
        guard file.count > 8, file.prefix(4).elementsEqual("AEG1".utf8) else { throw Failure.notAGuide }
        let length = file[4..<8].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard length > 0, 8 + length <= file.count else { throw Failure.damaged }
        start = 8 + length
        let index = try JSONDecoder().decode(Index.self, from: Self.inflate(file.subdata(in: 8..<start)))
        figure = index.figure
        moves = index.lifts
        front = FigureSide(index.front, name: .front, areas: index.figure)
        back = FigureSide(index.back, name: .back, areas: index.figure)
        byName = Dictionary(moves.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        byAlias = Dictionary(
            moves.flatMap { move in move.aliases.map { (Self.key($0), move) } }, uniquingKeysWith: { a, _ in a })
        byWords = Dictionary(
            moves.flatMap { move in ([move.name] + move.aliases).map { (Self.words($0, equipment: move.equipment), move) } },
            uniquingKeysWith: { a, _ in a })
    }

    /// A packed part of the file.
    func block(_ at: [Int]) throws -> Data {
        guard at.count == 3, at[0] >= 0, at[1] > 0, start + at[0] + at[1] <= file.count else { throw Failure.damaged }
        let raw = try Self.inflate(file.subdata(in: start + at[0]..<start + at[0] + at[1]))
        guard raw.count == at[2] else { throw Failure.damaged }
        return raw
    }

    private static func inflate(_ data: Data) throws -> Data {
        try (data as NSData).decompressed(using: .zlib) as Data
    }

    // MARK: Which drawing is an exercise's

    /// The drawing of an exercise, or nil: one of the owner's own that is
    /// like none of the standard ones. Only a sure match counts, for a
    /// wrong movement is worse than none.
    public func move(name: String, equipment: String, sourceRef: String? = nil) -> Move? {
        // Taken from the catalog: it keeps its drawing under a new name.
        if let ref = sourceRef, ref.hasPrefix("catalog:"), let move = byName[Self.key(String(ref.dropFirst(8)))] { return move }
        let key = Self.key(name)
        if let move = byWords[Self.words(name, equipment: equipment)] { return move }
        guard let move = byName[key] ?? byAlias[key] else { return nil }
        // A bench press with dumbbells is not done like one with a bar.
        let pair: Set = [equipment, move.equipment]
        let alike = pair.count == 1 || pair.contains("other") || pair == ["machine", "cable"] || pair == ["bodyweight", "dumbbell"]
        return alike ? move : nil
    }

    static func key(_ name: String) -> String {
        String(String.UnicodeScalarView(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// The words of a name in no order, without plurals and without the
    /// equipment, which stands beside them: "Barbell Back Squats" and
    /// "Back Squat" with a barbell are one.
    static func words(_ name: String, equipment: String) -> String {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map { word -> String in
            word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : String(word)
        }
        return Set(words).subtracting([equipment]).sorted().joined(separator: " ") + "|" + equipment
    }

    /// Whose work the figure is made from, with links. CC BY 4.0 asks for
    /// this where it is shown, and for saying that it was changed.
    public static let credit = try! AttributedString(
        markdown: "Figure rebuilt and redrawn from [human-muscle-rig](https://github.com/robin38n/human-muscle-rig) © 2026 Robin Neubauer, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Adapted from BodyParts3D, © The Database Center for Life Science licensed under CC Attribution 4.0 International ([source](https://dbarchive.biosciencedbc.jp/en/bodyparts3d/)).")

    // MARK: Muscles in words

    public static func word(_ area: String) -> String {
        switch area {
        case "front_delts": return "front shoulders"
        case "side_delts": return "side shoulders"
        case "rear_delts": return "rear shoulders"
        case "adductors": return "inner thighs"
        default: return area.replacingOccurrences(of: "_", with: " ")
        }
    }

    public static func words(_ areas: [String]) -> String { areas.map(word).joined(separator: ", ") }
}

/// What lights up on the figure: the main muscles and the ones beside them,
/// or, for a whole routine, each muscle by how much is done for it.
public struct FigureWork: Hashable, Sendable {
    public let main: Set<String>
    public let also: Set<String>
    /// 0 to 1 for each muscle of a routine, 1 for the one worked most. Nil
    /// for one exercise, which has main muscles and helpers instead.
    public let heat: [String: Double]?

    public init(main: some Sequence<String>, also: some Sequence<String>) {
        self.main = Set(main)
        self.also = Set(also).subtracting(self.main)
        heat = nil
    }

    public init(_ move: ExerciseGuide.Move) { self.init(main: move.main, also: move.also) }

    /// What a set counts for a muscle that only helps in it, as in reps'
    /// recovery estimate.
    public static let helping = 0.5

    /// A routine's, by sets: the ones a muscle is the focus of, and the
    /// ones it helps in. A muscle that is the focus of any is a main one.
    /// The one with the most is the brightest, and the others stand in
    /// proportion to it.
    public init(focus: [String: Double], accessory: [String: Double]) {
        let focus = focus.filter { $0.value > 0 }, accessory = accessory.filter { $0.value > 0 }
        let sum = focus.merging(accessory.mapValues { $0 * Self.helping }, uniquingKeysWith: +), most = sum.values.max() ?? 1
        main = Set(focus.keys)
        also = Set(accessory.keys).subtracting(focus.keys)
        heat = sum.mapValues { $0 / most }
    }

    /// `heat` by an area's number.
    func heats(_ index: Figure.Index) -> [CGFloat]? {
        guard let heat else { return nil }
        var out = [CGFloat](repeating: 0, count: 256)
        for (name, value) in heat {
            for id in index.numbers(of: name) { out[id] = CGFloat(value) }
        }
        return out
    }

    /// 2 for a main area, 1 for one beside it, else 0, by an area's number.
    func table(_ index: Figure.Index) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 256)
        for (names, value) in [(also, UInt8(1)), (main, 2)] {
            for name in names {
                for id in index.numbers(of: name) { out[id] = value }
            }
        }
        return out
    }
}
