import AegisCore
import Compression
import CryptoKit
import Foundation

/// The one file a backup is: what it holds, then the stores' files. There
/// are two kinds, told apart by the first line: everything in Aegis Health,
/// and a trainer's clients in Aegis (`ClientBackup`).
///
/// Layout, all integers big-endian:
///
///     "AEGIS HEALTH\n"   what it is
///     UInt32             the format's version, 2
///     the lock's header  (`BackupSeal`)
///     sealed pieces:
///         the manifest   JSON (`Manifest`): each file's path, size and SHA-256
///         the files, in the manifest's order, in chunks of at most 4 MB:
///             UInt32     bytes once unpacked, the top bit set when not
///                        compressed
///             the bytes  (raw deflate)
///
/// The device that made it opens it by itself, any other with the owner's
/// passphrase. To anyone else it says what it is and about how much it holds.
///
/// Version 1 was not sealed. It is still read, and never written: after the
/// version came the manifest's length (UInt32), its SHA-256 and the manifest,
/// then the chunks, each with its stored length (UInt32, the top bit set
/// when not compressed) and its unpacked length (UInt32).
public enum BackupFile {
    public static let magic = Data("AEGIS HEALTH\n".utf8)
    static let version: UInt32 = 2
    public static let pathExtension = "aegishealth"
    static let chunk = 4 << 20
    private static let rawBit: UInt32 = 1 << 31
    private static let longestManifest: UInt32 = 1 << 20

    public struct Manifest: Codable, Equatable {
        public struct File: Codable, Equatable {
            public var path: String
            public var size: Int
            public var sha256: String
        }

        /// When it was made, and by which version of the app.
        public var made: Date
        public var app: String
        public var files: [File]
    }

    public enum Failure: Error, Equatable {
        case notABackup
        case newer
        case damaged
        case noSpace
        case needsPassphrase
        case wrongPassphrase
        case noPassphraseSet
        case other(String)

        /// Each says what is so; that nothing was changed is said beside it.
        public var message: String {
            switch self {
            case .notABackup: return "This is not a file that \(HostApp.name) saved as a backup."
            case .newer: return "This file was made by a newer version of \(HostApp.name). Update the app, then restore it."
            case .damaged: return "This file is damaged or incomplete. If you have another copy, try that one."
            case .noSpace: return "There is not enough free space on this \(HostApp.device) to restore the file."
            case .needsPassphrase: return "This file was not made by this installation of the app. Type the passphrase it was saved with."
            case .wrongPassphrase: return "That is not the passphrase this file was saved with."
            case .noPassphraseSet: return "Set a passphrase first."
            case .other(let why): return "The file could not be used: \(why)"
            }
        }
    }

    // MARK: Writing

    /// Writes the files at `paths` under `folder` into one file at `url`,
    /// locked for this device and for the owner's passphrase.
    public static func write(
        _ paths: [String], from folder: URL, to url: URL, made: Date, app: String, device: DeviceKey, recovery: RecoveryLock, magic: Data = magic
    ) throws {
        let files = try paths.map { path in
            let (size, sum) = try digest(folder.appendingPathComponent(path))
            return Manifest.File(path: path, size: size, sha256: sum)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let manifest = try encoder.encode(Manifest(made: made, app: app, files: files))
        let seal = try BackupSeal(after: magic + bytes(version), device: device, recovery: recovery)

        // Made beside its final name, so that a file of that name is whole.
        let part = url.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let out = try FileHandle(forWritingTo: part)
            defer { try? out.close() }
            try out.write(contentsOf: seal.header)
            // One piece is held back: the last is sealed as the last.
            var waiting = manifest
            var count: UInt32 = 0
            func put(last: Bool) throws {
                let sealed = try seal.seal(waiting, number: count, last: last)
                try out.write(contentsOf: bytes(UInt32(sealed.count)))
                try out.write(contentsOf: sealed)
                count += 1
            }
            for path in paths {
                try eachChunk(of: folder.appendingPathComponent(path)) { data in
                    try put(last: false)
                    let packed = deflate(data)
                    waiting = bytes(UInt32(data.count) | (packed == nil ? rawBit : 0)) + (packed ?? data)
                }
            }
            try put(last: true)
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
    static func manifest(of url: URL, device: DeviceKey?, passphrase: String?) throws -> Manifest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try Reader(file, magic: magic, device: device, passphrase: passphrase).manifest
    }

    private static func format(of file: FileHandle, magic: Data) throws -> UInt32 {
        guard try file.read(upToCount: magic.count) == magic else { throw Failure.notABackup }
        let format = try number(file)
        guard format <= version else { throw Failure.newer }
        guard format > 0 else { throw Failure.damaged }
        return format
    }

    /// A file's manifest, then its chunks one after another, of either version.
    private struct Reader {
        let manifest: Manifest
        private let file: FileHandle
        private var seal: BackupSeal?
        private var count: UInt32 = 0
        /// The length of the piece that comes next; nil after the last.
        private var next: Int?

        init(_ file: FileHandle, magic: Data, device: DeviceKey?, passphrase: String?) throws {
            self.file = file
            let format = try BackupFile.format(of: file, magic: magic)
            let json: Data
            if format == 1 {
                let length = try number(file)
                guard length <= longestManifest else { throw Failure.damaged }
                let sum = try exactly(32, file)
                json = try exactly(Int(length), file)
                guard Data(SHA256.hash(data: json)) == sum else { throw Failure.damaged }
            } else {
                let seal = try BackupSeal(after: magic + bytes(format), from: file, device: device, passphrase: passphrase)
                let length = Int(try number(file))
                guard length <= Int(longestManifest) + BackupSeal.tag else { throw Failure.damaged }
                let sealed = try exactly(length, file)
                next = try Self.length(file)
                json = try seal.open(sealed, number: 0, last: next == nil)
                count = 1
                self.seal = seal
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let manifest = try? decoder.decode(Manifest.self, from: json) else { throw Failure.damaged }
            self.manifest = manifest
        }

        /// The next chunk, unpacked: at most `left` bytes.
        mutating func chunk(left: Int) throws -> Data {
            let head: UInt32, size: Int, data: Data
            if let seal {
                guard let length = next else { throw Failure.damaged }
                let sealed = try exactly(length, file)
                next = try Self.length(file)
                let piece = try seal.open(sealed, number: count, last: next == nil)
                let (more, over) = count.addingReportingOverflow(1)
                guard !over, piece.count > 4 else { throw Failure.damaged }
                count = more
                head = number(piece.prefix(4))
                size = Int(head & ~rawBit)
                data = Data(piece.dropFirst(4))
            } else {
                head = try number(file)
                size = Int(try number(file))
                let stored = Int(head & ~rawBit)
                guard stored <= BackupFile.chunk else { throw Failure.damaged }
                data = try exactly(stored, file)
            }
            guard size > 0, size <= min(BackupFile.chunk, left) else { throw Failure.damaged }
            let plain = head & rawBit != 0 ? data : inflate(data, size: size)
            guard let plain, plain.count == size else { throw Failure.damaged }
            return plain
        }

        /// There is nothing after what the manifest names.
        func finish() throws {
            if next != nil { throw Failure.damaged }
            if let more = try file.read(upToCount: 1), !more.isEmpty { throw Failure.damaged }
        }

        /// Nil at the end of the file.
        private static func length(_ file: FileHandle) throws -> Int? {
            guard let data = try file.read(upToCount: 4), !data.isEmpty else { return nil }
            let length = Int(number(data))
            guard data.count == 4, length >= BackupSeal.tag, length <= BackupFile.chunk + 4 + BackupSeal.tag else { throw Failure.damaged }
            return length
        }
    }

    /// Unpacks the file into `folder`. It must hold exactly `paths`, and
    /// after them only ones that `also` knows, no name twice, each
    /// as long as and with the sum its manifest says, and nothing after
    /// them. On a failure what was unpacked is to be thrown away.
    @discardableResult
    public static func unpack(
        _ url: URL, paths: [String], also: (String) -> Bool = { _ in false }, into folder: URL, device: DeviceKey?, passphrase: String?, magic: Data = magic
    ) throws -> Manifest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var reader = try Reader(file, magic: magic, device: device, passphrase: passphrase)
        let manifest = reader.manifest
        // Only these names are ever written, whatever the file asks for.
        let names = manifest.files.map(\.path)
        guard names.prefix(paths.count) == paths[...], names.dropFirst(paths.count).allSatisfy(also), Set(names).count == names.count,
              manifest.files.allSatisfy({ $0.size >= 0 }) else { throw Failure.damaged }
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
                try autoreleasepool {
                    let plain = try reader.chunk(left: left)
                    sum.update(data: plain)
                    try out.write(contentsOf: plain)
                    left -= plain.count
                }
            }
            guard hex(sum.finalize()) == entry.sha256 else { throw Failure.damaged }
            try out.synchronize()
        }
        try reader.finish()
        return manifest
    }

    // MARK: Pieces

    static func bytes(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }

    static func exactly(_ count: Int, _ file: FileHandle) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try file.read(upToCount: count), data.count == count else { throw Failure.damaged }
        return data
    }

    private static func number(_ file: FileHandle) throws -> UInt32 {
        number(try exactly(4, file))
    }

    static func number(_ data: Data) -> UInt32 { data.reduce(0) { $0 << 8 | UInt32($1) } }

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
