import CommonCrypto
import CryptoKit
import Foundation
import Security

/// The key by which this device opens the backup files it made: in the
/// Secure Enclave where there is one, which never gives it out.
public enum DeviceKey {
    case enclave(SecureEnclave.P256.KeyAgreement.PrivateKey)
    case plain(P256.KeyAgreement.PrivateKey)

    static func make() throws -> DeviceKey {
        if SecureEnclave.isAvailable, let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey() { return .enclave(key) }
        return .plain(P256.KeyAgreement.PrivateKey())
    }

    /// As it is kept. An Enclave's key is a reference only that Enclave reads.
    var kept: Data {
        switch self {
        case .enclave(let key): Data([1]) + key.dataRepresentation
        case .plain(let key): Data([0]) + key.rawRepresentation
        }
    }

    init?(kept: Data) {
        let rest = Data(kept.dropFirst())
        switch kept.first {
        case 1:
            guard let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: rest) else { return nil }
            self = .enclave(key)
        case 0:
            guard let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: rest) else { return nil }
            self = .plain(key)
        default: return nil
        }
    }

    var publicKey: P256.KeyAgreement.PublicKey {
        switch self {
        case .enclave(let key): key.publicKey
        case .plain(let key): key.publicKey
        }
    }

    func open(_ wrapped: Data, suite: HPKE.Ciphersuite, info: Data, after: Data) throws -> SymmetricKey {
        switch self {
        case .enclave(let key): try BackupSeal.unwrap(wrapped, with: key, info: info, after: after)
        case .plain(let key): try BackupSeal.unwrap(wrapped, with: key, info: info, after: after)
        }
    }
}

/// The owner's recovery key. Its private half is locked with their
/// passphrase and goes into every file; the passphrase itself is nowhere.
/// So it is typed once when it is set, and then only to restore elsewhere.
///
/// The lock, 97 bytes:
///
///     UInt8              how the passphrase becomes a key: 1, PBKDF2-HMAC-SHA256
///     UInt32             its rounds
///     32 bytes           its salt
///     12 + 32 + 16       the private key under AES-256-GCM
public struct RecoveryLock {
    static let length = 1 + 4 + 32 + 12 + 32 + 16
    static let pbkdf2: UInt8 = 1
    /// OWASP's figure for PBKDF2-HMAC-SHA256.
    static let rounds: UInt32 = 600_000
    /// What a file may ask for. Above it, a made-up file would keep the
    /// device busy for minutes.
    static let allowedRounds: ClosedRange<UInt32> = 100_000...5_000_000

    let publicKey: P256.KeyAgreement.PublicKey
    let bytes: Data

    init(passphrase: String) throws {
        let key = P256.KeyAgreement.PrivateKey()
        publicKey = key.publicKey
        let start = Data([Self.pbkdf2]) + BackupFile.bytes(Self.rounds) + BackupSeal.random(32)
        let lock = try Self.stretch(passphrase, salt: start.suffix(32), rounds: Self.rounds)
        guard let sealed = try AES.GCM.seal(key.rawRepresentation, using: lock, authenticating: start).combined else {
            throw BackupFile.Failure.other("the recovery key could not be locked")
        }
        bytes = start + sealed
    }

    /// As it is kept: the public half, then the lock.
    var kept: Data { publicKey.x963Representation + bytes }

    init?(kept: Data) {
        guard kept.count == 65 + Self.length, let key = try? P256.KeyAgreement.PublicKey(x963Representation: kept.prefix(65)) else { return nil }
        publicKey = key
        bytes = Data(kept.suffix(Self.length))
    }

    /// The private key in a file's lock.
    static func open(_ lock: Data, passphrase: String) throws -> P256.KeyAgreement.PrivateKey {
        let lock = Data(lock)
        guard lock.count == length else { throw BackupFile.Failure.damaged }
        guard lock[0] == pbkdf2 else { throw BackupFile.Failure.newer }
        let rounds = BackupFile.number(lock[1..<5])
        guard allowedRounds.contains(rounds) else { throw BackupFile.Failure.damaged }
        let key = try stretch(passphrase, salt: lock[5..<37], rounds: rounds)
        guard let box = try? AES.GCM.SealedBox(combined: lock[37...]),
              let raw = try? AES.GCM.open(box, using: key, authenticating: lock[..<37])
        else { throw BackupFile.Failure.wrongPassphrase }
        guard let found = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) else { throw BackupFile.Failure.damaged }
        return found
    }

    /// The same letters typed on another keyboard can be other code points,
    /// so they are brought to one form first.
    static func stretch(_ passphrase: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        let password = Array(passphrase.precomposedStringWithCanonicalMapping.utf8CString)
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { salt in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), password, password.count - 1,
                salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        }
        guard status == kCCSuccess else { throw BackupFile.Failure.other("the passphrase could not be used (\(status))") }
        return SymmetricKey(data: out)
    }

    static let shortest = 12

    /// Why a new passphrase will not do, or nil.
    public static func problem(_ first: String, again: String) -> String? {
        if first.count < shortest { return "Use at least \(shortest) characters. Four or more unrelated words work well." }
        if Set(first).count < 5 { return "That is too easy to guess. Four or more unrelated words work well." }
        if first != again { return "The two are not the same." }
        return nil
    }
}

// MARK: Where they are kept

/// A small secret under a name.
public protocol SecretStore: Sendable {
    /// Nil when there is none. It throws when it cannot say, so that a key
    /// is never replaced because it could not be read for a moment.
    func read(_ name: String) throws -> Data?
    func write(_ data: Data?, _ name: String) throws
}

/// The Keychain: this device only, never synced, and readable only while
/// the device is unlocked.
public struct KeychainSecrets: SecretStore {
    private let service: String

    public init(service: String = "dev.aegis.health.backup") { self.service = service }

    private func item(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    public func read(_ name: String) throws -> Data? {
        var query = item(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw failure(status) }
        return data
    }

    public func write(_ data: Data?, _ name: String) throws {
        guard let data else {
            let gone = SecItemDelete(item(name) as CFDictionary)
            guard gone == errSecSuccess || gone == errSecItemNotFound else { throw failure(gone) }
            return
        }
        var status = SecItemUpdate(item(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = item(name)
            new[kSecValueData as String] = data
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            new[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    private func failure(_ status: OSStatus) -> BackupFile.Failure {
        .other("the Keychain did not answer (\(status)). Unlock the device and try again")
    }
}

/// This device's keys for backup files.
public struct BackupKeys {
    public static let setKey = "aegis.health.backup.passphrase.at"
    private static let device = "device", recovery = "recovery"

    var secrets: any SecretStore
    var defaults: UserDefaults
    private let setKey: String

    public init(secrets: any SecretStore = KeychainSecrets(), defaults: UserDefaults = .standard, setKey: String = setKey) {
        (self.secrets, self.defaults, self.setKey) = (secrets, defaults, setKey)
    }

    /// When the passphrase was set; nil before there is one. The Keychain
    /// can outlive the app, this does not: an app that was deleted and
    /// installed again asks for a passphrase anew.
    public var passphraseSet: Date? { defaults.object(forKey: setKey) as? Date }

    /// Files made from now on are locked with this one. Files made before
    /// keep the one they have.
    public func setPassphrase(_ passphrase: String, now: Date = Date()) throws {
        try secrets.write(RecoveryLock(passphrase: passphrase).kept, Self.recovery)
        defaults.set(now, forKey: setKey)
    }

    public func recoveryLock() throws -> RecoveryLock {
        guard passphraseSet != nil, let kept = try secrets.read(Self.recovery), let lock = RecoveryLock(kept: kept) else {
            defaults.removeObject(forKey: setKey)
            throw BackupFile.Failure.noPassphraseSet
        }
        return lock
    }

    /// The device's key, if it has one it can still use.
    public func deviceKey() throws -> DeviceKey? { try secrets.read(Self.device).flatMap(DeviceKey.init(kept:)) }

    /// The same, made when there is none. It has to have been kept before a
    /// file relies on it.
    public func deviceKeyOrNew() throws -> DeviceKey {
        if let key = try deviceKey() { return key }
        try secrets.write(DeviceKey.make().kept, Self.device)
        guard let key = try deviceKey() else { throw BackupFile.Failure.other("this device's key was not kept") }
        return key
    }
}
