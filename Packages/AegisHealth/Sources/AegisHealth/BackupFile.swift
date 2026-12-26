import Compression
import CryptoKit
import Foundation

/// The one file a backup is: what it holds, then the stores' files.
///
/// Layout, all integers big-endian:
///
///     "AEGIS HEALTH\n"   what it is
///     UInt32             the format's version
///     UInt32             the manifest's length
///     32 bytes           the manifest's SHA-256
///     the manifest       JSON (`Manifest`): each file's path, size and SHA-256
///     the files, in the manifest's order, in chunks of at most 4 MB:
///         UInt32         bytes stored, the top bit set when not compressed
///         UInt32         bytes once unpacked
///         the bytes      (raw deflate)
///
/// Nothing in it is secret or sealed: it is plain health data, which the
/// app says where it is made.
enum BackupFile {
    static let magic = Data("AEGIS HEALTH\n".utf8)
    static let version: UInt32 = 1
    static let pathExtension = "aegishealth"
    static let chunk = 4 << 20
    private static let rawBit: UInt32 = 1 << 31
    private static let longestManifest: UInt32 = 1 << 20

    struct Manifest: Codable, Equatable {
        struct File: Codable, Equatable {
            var path: String
            var size: Int
            var sha256: String
        }

        /// When it was made, and by which version of the app.
        var made: Date
        var app: String
        var files: [File]
    }

    enum Failure: Error, Equatable {
        case notABackup
        case newer
        case damaged
        case noSpace
        case other(String)

        /// Each says what is so; that nothing was changed is said beside it.
        var message: String {
            switch self {
            case .notABackup: return "This is not an Aegis Health backup file."
            case .newer: return "This file was made by a newer version of Aegis Health. Update the app, then restore it."
            case .damaged: return "This file is damaged or incomplete. If you have another copy, try that one."
            case .noSpace: return "There is not enough free space on this iPhone to restore the file."
            case .other(let why): return "The file could not be used: \(why)"
            }
        }
    }

    // MARK: Writing

    /// Writes the files at `paths` under `folder` into one file at `url`.
    static func write(_ paths: [String], from folder: URL, to url: URL, made: Date, app: String) throws {
        let files = try paths.map { path in
            let (size, sum) = try digest(folder.appendingPathComponent(path))
            return Manifest.File(path: path, size: size, sha256: sum)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let manifest = try encoder.encode(Manifest(made: made, app: app, files: files))

        // Made beside its final name, so that a file of that name is whole.
        let part = url.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let out = try FileHandle(forWritingTo: part)
            defer { try? out.close() }
            try out.write(contentsOf: magic + bytes(version) + bytes(UInt32(manifest.count)) + Data(SHA256.hash(data: manifest)) + manifest)
            for path in paths {
                try eachChunk(of: folder.appendingPathComponent(path)) { data in
                    let packed = deflate(data)
                    try out.write(contentsOf: bytes(UInt32(packed?.count ?? data.count) | (packed == nil ? rawBit : 0)))
                    try out.write(contentsOf: bytes(UInt32(data.count)))
                    try out.write(contentsOf: packed ?? data)
                }
            }
            try out.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: part, to: url)
    }

    // MARK: Reading

    /// What the file says it holds, without unpacking it.
    static func manifest(of url: URL) throws -> Manifest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try manifest(from: file)
    }

    private static func manifest(from file: FileHandle) throws -> Manifest {
        guard try file.read(upToCount: magic.count) == magic else { throw Failure.notABackup }
        let format = try number(file)
        guard format <= version else { throw Failure.newer }
        guard format > 0 else { throw Failure.damaged }
        let length = try number(file)
        guard length <= longestManifest else { throw Failure.damaged }
        let sum = try exactly(32, file)
        let json = try exactly(Int(length), file)
        guard Data(SHA256.hash(data: json)) == sum else { throw Failure.damaged }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(Manifest.self, from: json) else { throw Failure.damaged }
        return manifest
    }

    /// Unpacks the file into `folder`. It must hold exactly `paths`, each
    /// as long as and with the sum its manifest says, and nothing after
    /// them. On a failure what was unpacked is to be thrown away.
    @discardableResult
    static func unpack(_ url: URL, paths: [String], into folder: URL) throws -> Manifest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let manifest = try manifest(from: file)
        // Only these names are ever written, whatever the file asks for.
        guard manifest.files.map(\.path) == paths, manifest.files.allSatisfy({ $0.size >= 0 }) else { throw Failure.damaged }
        let needed = manifest.files.reduce(0.0) { $0 + Double($1.size) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free > 0, Double(free) < needed * 1.2 {
            throw Failure.noSpace
        }
        for entry in manifest.files {
            let target = folder.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            var left = entry.size
            var sum = SHA256()
            while left > 0 {
                let head = try number(file)
                let stored = Int(head & ~rawBit), size = Int(try number(file))
                guard size > 0, size <= min(chunk, left), stored <= chunk else { throw Failure.damaged }
                let data = try exactly(stored, file)
                let plain = head & rawBit != 0 ? data : inflate(data, size: size)
                guard let plain, plain.count == size else { throw Failure.damaged }
                sum.update(data: plain)
                try out.write(contentsOf: plain)
                left -= size
            }
            guard hex(sum.finalize()) == entry.sha256 else { throw Failure.damaged }
            try out.synchronize()
        }
        if let more = try file.read(upToCount: 1), !more.isEmpty { throw Failure.damaged }
        return manifest
    }

    // MARK: Pieces

    private static func bytes(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }

    private static func exactly(_ count: Int, _ file: FileHandle) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try file.read(upToCount: count), data.count == count else { throw Failure.damaged }
        return data
    }

    private static func number(_ file: FileHandle) throws -> UInt32 {
        try exactly(4, file).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func eachChunk(of url: URL, _ body: (Data) throws -> Void) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        while true {
            let more = try autoreleasepool { () -> Bool in
                guard let data = try file.read(upToCount: chunk), !data.isEmpty else { return false }
                try body(data)
                return true
            }
            if !more { return }
        }
    }

    private static func digest(_ url: URL) throws -> (Int, String) {
        var size = 0
        var sum = SHA256()
        try eachChunk(of: url) { data in
            size += data.count
            sum.update(data: data)
        }
        return (size, hex(sum.finalize()))
    }

    /// Nil when it would not get smaller.
    private static func deflate(_ data: Data) -> Data? {
        code(data, room: data.count, compression_encode_buffer)
    }

    private static func inflate(_ data: Data, size: Int) -> Data? {
        code(data, room: size, compression_decode_buffer)
    }

    private typealias Coder = (
        UnsafeMutablePointer<UInt8>, Int, UnsafePointer<UInt8>, Int, UnsafeMutableRawPointer?, compression_algorithm
    ) -> Int

    private static func code(_ data: Data, room: Int, _ coder: Coder) -> Data? {
        var out = Data(count: room)
        let written = out.withUnsafeMutableBytes { to in
            data.withUnsafeBytes { from -> Int in
                guard let t = to.bindMemory(to: UInt8.self).baseAddress, let f = from.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return coder(t, room, f, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return out.prefix(written)
    }
}
