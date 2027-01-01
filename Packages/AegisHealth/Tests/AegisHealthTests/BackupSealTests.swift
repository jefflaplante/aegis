@testable import AegisBackup
@testable import AegisHealth
import Compression
import CryptoKit
import Foundation
import XCTest

/// Secrets in memory, as one device's Keychain.
final class MemorySecrets: SecretStore, @unchecked Sendable {
    private var kept: [String: Data] = [:]
    private let lock = NSLock()
    var fails = false

    func read(_ name: String) throws -> Data? {
        if fails { throw BackupFile.Failure.other("locked") }
        return lock.withLock { kept[name] }
    }

    func write(_ data: Data?, _ name: String) throws {
        if fails { throw BackupFile.Failure.other("locked") }
        lock.withLock { kept[name] = data }
    }
}

extension BackupKeys {
    static func forTests() -> BackupKeys {
        BackupKeys(secrets: MemorySecrets(), defaults: UserDefaults(suiteName: "backup-keys-\(UUID().uuidString)")!)
    }
}

/// The lock on a backup file: who opens it, and that no change to it goes
/// unnoticed.
final class BackupSealTests: XCTestCase {
    private var base = URL(fileURLWithPath: "/")
    private let keys = BackupKeys.forTests()
    private let passphrase = "quiet lamp orbit seven"
    private let paths = ["a/one", "empty", "two"]
    private var contents: [String: Data] = [:]
    /// Where the pieces begin: the name, the version and the lock's header.
    private let headerLength = 13 + 4 + 97 + 113 + 16 + 8 + 113 + 7 + 32

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("seal-\(UUID().uuidString)")
        // Three chunks that do not compress, nothing, and one that does.
        contents = ["a/one": BackupSeal.random(64 << 10), "empty": Data(), "two": Data(repeating: 7, count: 5000)]
        var long = Data()
        while long.count < 2 * BackupFile.chunk + 10 { long += contents["a/one"]! + BackupSeal.random(8) }
        contents["a/one"] = long
        for (path, data) in contents {
            let url = base.appendingPathComponent("from/\(path)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        try keys.setPassphrase(passphrase)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    private func make(_ name: String = "file") throws -> Data {
        let url = base.appendingPathComponent(name)
        try BackupFile.write(
            paths, from: base.appendingPathComponent("from"), to: url, made: Date(timeIntervalSince1970: 1_800_000_000), app: "1.0",
            device: keys.deviceKeyOrNew(), recovery: keys.recoveryLock())
        return try Data(contentsOf: url)
    }

    private func open(_ data: Data, device: DeviceKey? = nil, passphrase: String? = nil) throws -> [String: Data] {
        let url = base.appendingPathComponent("tried"), into = base.appendingPathComponent("into-\(UUID().uuidString)")
        try data.write(to: url)
        try BackupFile.unpack(url, paths: paths, into: into, device: device, passphrase: passphrase)
        return try Dictionary(uniqueKeysWithValues: paths.map { ($0, try Data(contentsOf: into.appendingPathComponent($0))) })
    }

    private func refused(_ data: Data, _ want: BackupFile.Failure, _ what: String, device: DeviceKey? = nil, passphrase: String? = nil) {
        XCTAssertThrowsError(try open(data, device: device, passphrase: passphrase), what) {
            XCTAssertEqual($0 as? BackupFile.Failure, want, what)
        }
    }

    /// The header's own checksum made right again, as someone who changes a
    /// file on purpose would.
    private func resealed(_ data: Data) -> Data {
        let end = headerLength - 32
        return data.prefix(end) + Data(SHA256.hash(data: data.prefix(end))) + data.dropFirst(headerLength)
    }

    /// The pieces after the header, each with its length.
    private func pieces(_ data: Data) -> [Data] {
        var out: [Data] = [], at = headerLength
        while at < data.count {
            let length = Int(BackupFile.number(data[at..<at + 4]))
            out.append(Data(data[at..<at + 4 + length]))
            at += 4 + length
        }
        return out
    }

    func testBothWaysIn() throws {
        let file = try make()
        XCTAssertEqual(try open(file, device: keys.deviceKey()), contents)
        XCTAssertEqual(try open(file, passphrase: passphrase), contents)
        XCTAssertEqual(try open(file, device: DeviceKey.make(), passphrase: passphrase), contents)
        refused(file, .needsPassphrase, "another device", device: try DeviceKey.make())
        refused(file, .needsPassphrase, "no key")
        refused(file, .wrongPassphrase, "another passphrase", passphrase: passphrase + " ")
    }

    func testTheSamePassphraseTypedElsewhereIsTheSame() throws {
        try keys.setPassphrase("caf\u{E9} lamp orbit seven")
        XCTAssertEqual(try open(try make(), passphrase: "cafe\u{301} lamp orbit seven"), contents)
    }

    /// Changing the passphrase is for new files; the device opens both.
    func testAnOldFileKeepsItsPassphrase() throws {
        let old = try make()
        try keys.setPassphrase("nine copper windows sleep")
        let new = try make()
        XCTAssertEqual(try open(old, passphrase: passphrase), contents)
        refused(old, .wrongPassphrase, "the new one on the old file", passphrase: "nine copper windows sleep")
        XCTAssertEqual(try open(new, passphrase: "nine copper windows sleep"), contents)
        refused(new, .wrongPassphrase, "the old one on the new file", passphrase: passphrase)
        for file in [old, new] { XCTAssertEqual(try open(file, device: keys.deviceKey()), contents) }
    }

    func testEveryPartOfTheHeaderIsAuthenticated() throws {
        let file = try make(), device = try XCTUnwrap(keys.deviceKey())
        // One byte in each part, from the version on.
        for at in [17, 18, 30, 60, 90, 114, 190, 230, 244, 252, 330, 366, 370] {
            var bad = file
            bad[at] ^= 1
            refused(bad, .damaged, "byte \(at), the device", device: device)
            refused(bad, .damaged, "byte \(at), the passphrase", passphrase: passphrase)
            // With the checksum put right the seals still say no, by
            // whichever way in.
            XCTAssertThrowsError(try open(resealed(bad), device: device), "byte \(at) put right, the device")
            XCTAssertThrowsError(try open(resealed(bad), passphrase: passphrase), "byte \(at) put right, the passphrase")
            XCTAssertThrowsError(try open(resealed(bad), device: device, passphrase: passphrase), "byte \(at) put right, both")
        }
        XCTAssertEqual(try open(resealed(file), device: device), contents, "the offsets are right")
    }

    /// The sealed keys of another file of the same owner do not fit.
    func testSealedKeysCannotBeSwapped() throws {
        let one = try make("one"), two = try make("two")
        for part in [114..<227, 251..<364] {
            var mixed = one
            mixed.replaceSubrange(part, with: two[part])
            XCTAssertThrowsError(try open(resealed(mixed), device: keys.deviceKey()))
            XCTAssertThrowsError(try open(resealed(mixed), passphrase: passphrase))
        }
        XCTAssertThrowsError(try open(Data(one.prefix(headerLength)) + two.dropFirst(headerLength), device: keys.deviceKey()))
    }

    func testPiecesCannotBeChangedMovedCutOrAdded() throws {
        let file = try make(), device = try XCTUnwrap(keys.deviceKey())
        let header = Data(file.prefix(headerLength)), all = pieces(file)
        XCTAssertEqual(all.count, 5, "the manifest and four chunks")
        func put(_ pieces: [Data]) -> Data { pieces.reduce(header, +) }
        XCTAssertEqual(try open(put(all), device: device), contents)

        for n in all.indices {
            var bad = all
            bad[n][10] ^= 1
            refused(put(bad), .damaged, "a bit of piece \(n)", device: device)
            bad = all
            bad[n][all[n].count - 1] ^= 1
            refused(put(bad), .damaged, "the tag of piece \(n)", device: device)
            refused(put(Array(all.prefix(n))), .damaged, "the end cut off before piece \(n)", device: device)
            bad = all
            bad.remove(at: n)
            refused(put(bad), .damaged, "without piece \(n)", device: device)
            bad = all
            bad.insert(all[n], at: n)
            refused(put(bad), .damaged, "piece \(n) twice", device: device)
        }
        // Two whole chunks of one file have the same length.
        XCTAssertEqual(all[1].count, all[2].count)
        refused(put([all[0], all[2], all[1], all[3], all[4]]), .damaged, "two chunks swapped", device: device)
        refused(file + Data([0]), .damaged, "a byte after the end", device: device)
        refused(file.dropLast(), .damaged, "a byte short", device: device)
        refused(header + Data([0xFF, 0xFF, 0xFF, 0xFF]) + Data(count: 100), .damaged, "a piece of 4 GB", device: device)
    }

    /// A file may not keep the device busy, or ask for next to no work.
    func testTheRoundsAFileAsksForAreLimited() throws {
        let file = try make()
        for rounds: UInt32 in [0, 1, 99_999, 5_000_001, .max] {
            var bad = file
            bad.replaceSubrange(18..<22, with: BackupFile.bytes(rounds))
            let begun = Date()
            refused(resealed(bad), .damaged, "\(rounds) rounds", passphrase: passphrase)
            XCTAssertLessThan(Date().timeIntervalSince(begun), 1)
        }
    }

    /// RFC 7914's test vector for PBKDF2-HMAC-SHA256.
    func testTheStretchingIsPBKDF2() throws {
        let key = try RecoveryLock.stretch("Password", salt: Data("NaCl".utf8), rounds: 80_000)
        XCTAssertEqual(
            key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() },
            "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56")
    }

    /// Nothing readable: not the contents, their names, or when it was made.
    func testTheFileShowsNothing() throws {
        let file = try make()
        for word in ["a/one", "sha256", "2027", "files", "Mac", "iPhone", "iPad"] {
            // The start of it: three letters turn up by chance in 8 MB.
            XCTAssertNil(file.prefix(2000).range(of: Data(word.utf8)), word)
        }
        // No two files share a key, a mark or a sealed part that would say
        // they come from one device.
        let again = try make("again")
        XCTAssertNotEqual(file[227..<364], again[227..<364])
    }

    func testAPassphraseIsNeededFirstAndIsNotKept() throws {
        let secrets = MemorySecrets()
        let fresh = BackupKeys(secrets: secrets, defaults: UserDefaults(suiteName: "backup-keys-\(UUID().uuidString)")!)
        XCTAssertNil(fresh.passphraseSet)
        XCTAssertThrowsError(try fresh.recoveryLock()) { XCTAssertEqual($0 as? BackupFile.Failure, .noPassphraseSet) }
        try fresh.setPassphrase(passphrase)
        XCTAssertNotNil(fresh.passphraseSet)
        _ = try fresh.deviceKeyOrNew()
        for name in ["device", "recovery"] { XCTAssertNil(try secrets.read(name)?.range(of: Data(passphrase.utf8))) }
        // A Keychain that lost it, or one left by an app that was deleted.
        try secrets.write(nil, "recovery")
        XCTAssertThrowsError(try fresh.recoveryLock())
        XCTAssertNil(fresh.passphraseSet, "asked for again")
    }

    /// A Keychain that does not answer is not an empty one.
    func testTheDevicesKeyIsNotReplacedWhenItCannotBeRead() throws {
        let secrets = MemorySecrets()
        let keys = BackupKeys(secrets: secrets, defaults: UserDefaults(suiteName: "backup-keys-\(UUID().uuidString)")!)
        let had = try keys.deviceKeyOrNew().publicKey.x963Representation
        secrets.fails = true
        XCTAssertThrowsError(try keys.deviceKeyOrNew())
        secrets.fails = false
        XCTAssertEqual(try keys.deviceKeyOrNew().publicKey.x963Representation, had)
    }

    func testWhatAPassphraseHasToBe() {
        XCTAssertNotNil(RecoveryLock.problem("short", again: "short"))
        XCTAssertNotNil(RecoveryLock.problem("aaaaaaaaaaaaaaaa", again: "aaaaaaaaaaaaaaaa"))
        XCTAssertNotNil(RecoveryLock.problem(passphrase, again: passphrase + "x"))
        XCTAssertNil(RecoveryLock.problem(passphrase, again: passphrase))
    }
}

/// The writer of format 1, as it was before files were encrypted.
enum VersionOne {
    private static let rawBit: UInt32 = 1 << 31

    static func write(_ paths: [String], from folder: URL, to url: URL, made: Date, app: String) throws {
        let files = try paths.map { path in
            let (size, sum) = try digest(folder.appendingPathComponent(path))
            return BackupFile.Manifest.File(path: path, size: size, sha256: sum)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let manifest = try encoder.encode(BackupFile.Manifest(made: made, app: app, files: files))

        // Made beside its final name, so that a file of that name is whole.
        let part = url.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let out = try FileHandle(forWritingTo: part)
            defer { try? out.close() }
            try out.write(contentsOf: BackupFile.magic + bytes(1) + bytes(UInt32(manifest.count)) + Data(SHA256.hash(data: manifest)) + manifest)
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

    private static func bytes(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func eachChunk(of url: URL, _ body: (Data) throws -> Void) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        while true {
            let more = try autoreleasepool { () -> Bool in
                guard let data = try file.read(upToCount: BackupFile.chunk), !data.isEmpty else { return false }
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
