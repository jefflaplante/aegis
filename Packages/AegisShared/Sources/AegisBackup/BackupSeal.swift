import CryptoKit
import Foundation

/// How a backup file is locked (format 2): its header, and the sealed
/// pieces after it.
///
/// Each file has a random key of its own. The header holds that key twice:
/// sealed to the device that made the file, which opens its own files
/// without asking anything, and sealed to the owner's recovery key, whose
/// private half is in the header too, locked with their passphrase. That is
/// the way in on any other device.
///
/// The header follows the file's name and version, integers big-endian:
///
///     the passphrase's lock   (`RecoveryLock`, 97 bytes)
///     65 + 48 bytes           the file's key for the recovery key (HPKE)
///     16 bytes                random
///     8 bytes                 a mark by which a device knows its own files,
///                             and which says nothing to anyone else
///     65 + 48 bytes           the file's key for the device's key (HPKE)
///     7 bytes                 the start of every piece's nonce, random
///     32 bytes                SHA-256 of everything before it, so that
///                             damage here is not taken for a wrong passphrase
///
/// Then the pieces, each a UInt32 length and AES-256-GCM's output (the
/// sealed bytes and a 16-byte tag). A piece's nonce is the 7 bytes, its
/// number, and 1 for the last piece or 0: a piece left out, moved, repeated
/// or added, or an end cut off, does not open. The whole header, both
/// sealed keys in it, is authenticated with every piece.
struct BackupSeal {
    static let tag = 16
    private static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    private static let wrapLength = 65 + 32 + tag

    /// From the file's first byte to the end of the header.
    let header: Data
    private let prefix: Data
    private let key: SymmetricKey

    // MARK: Made and read

    /// A new file's, for this device and the owner's passphrase.
    init(after start: Data, device: DeviceKey, recovery: RecoveryLock) throws {
        key = SymmetricKey(size: .bits256)
        prefix = Self.random(7)
        var header = start + recovery.bytes
        header += try Self.wrap(key, to: recovery.publicKey, for: "recovery", after: header)
        let salt = Self.random(16)
        header += salt + Self.mark(device.publicKey, salt)
        header += try Self.wrap(key, to: device.publicKey, for: "device", after: header)
        header += prefix
        header += Data(SHA256.hash(data: header))
        self.header = header
    }

    /// The header of `file`, which stands after `start`. The device's key
    /// is tried first; the passphrase is wanted only when that is not the
    /// one the file was made with.
    init(after start: Data, from file: FileHandle, device: DeviceKey?, passphrase: String?) throws {
        func take(_ count: Int) throws -> Data {
            let data = try BackupFile.exactly(count, file)
            said += data
            return data
        }
        var said = start
        let lock = try take(RecoveryLock.length)
        let beforeRecovery = said
        let forRecovery = try take(Self.wrapLength)
        let salt = try take(16), mark = try take(8)
        let beforeDevice = said
        let forDevice = try take(Self.wrapLength)
        prefix = try take(7)
        let sum = try BackupFile.exactly(32, file)
        guard Data(SHA256.hash(data: said)) == sum else { throw BackupFile.Failure.damaged }
        header = said + sum

        if let device, mark == Self.mark(device.publicKey, salt) {
            // A file of this device whose key does not open was changed.
            guard let key = try? device.open(forDevice, suite: Self.suite, info: Self.info("device"), after: beforeDevice)
            else { throw BackupFile.Failure.damaged }
            self.key = key
        } else {
            guard let passphrase, !passphrase.isEmpty else { throw BackupFile.Failure.needsPassphrase }
            let recovery = try RecoveryLock.open(lock, passphrase: passphrase)
            guard let key = try? Self.unwrap(forRecovery, with: recovery, info: Self.info("recovery"), after: beforeRecovery)
            else { throw BackupFile.Failure.damaged }
            self.key = key
        }
    }

    // MARK: Pieces

    func seal(_ plain: Data, number: UInt32, last: Bool) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: nonce(number, last), authenticating: header)
        return box.ciphertext + box.tag
    }

    func open(_ sealed: Data, number: UInt32, last: Bool) throws -> Data {
        guard sealed.count >= Self.tag else { throw BackupFile.Failure.damaged }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: nonce(number, last), ciphertext: sealed.dropLast(Self.tag), tag: sealed.suffix(Self.tag))
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch { throw BackupFile.Failure.damaged }
    }

    private func nonce(_ number: UInt32, _ last: Bool) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: prefix + BackupFile.bytes(number) + Data([last ? 1 : 0]))
    }

    // MARK: The file's key

    private static func info(_ part: String) -> Data { Data("aegis health backup 2: \(part)".utf8) }

    private static func mark(_ key: P256.KeyAgreement.PublicKey, _ salt: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: salt, using: SymmetricKey(data: key.x963Representation))).prefix(8)
    }

    private static func wrap(_ key: SymmetricKey, to: P256.KeyAgreement.PublicKey, for part: String, after: Data) throws -> Data {
        var sender = try HPKE.Sender(recipientKey: to, ciphersuite: suite, info: info(part))
        let sealed = try sender.seal(key.withUnsafeBytes { Data($0) }, authenticating: after)
        let out = sender.encapsulatedKey + sealed
        guard out.count == wrapLength else { throw BackupFile.Failure.other("the file's key could not be sealed") }
        return out
    }

    static func unwrap<K: HPKEDiffieHellmanPrivateKey>(_ wrapped: Data, with key: K, info: Data, after: Data) throws -> SymmetricKey {
        var recipient = try HPKE.Recipient(
            privateKey: key, ciphersuite: suite, info: info, encapsulatedKey: Data(wrapped.prefix(65)))
        return SymmetricKey(data: try recipient.open(Data(wrapped.dropFirst(65)), authenticating: after))
    }

    static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}
