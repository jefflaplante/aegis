import CryptoKit
import Foundation

/// The file a client sends their trainer: a report, signed by the key the
/// client made for this trainer, and sealed to the trainer's key (HPKE).
/// A copy left in a mailbox or a conversation can be read by nobody else,
/// and nobody else can make one that passes for this client's.
///
///     "AEGIS PROGRESS\n", 1 byte version
///     16 bytes   random
///     8 bytes    a mark by which the trainer knows it is for them, and
///                which says nothing to anyone else
///     65 bytes   HPKE's encapsulated key
///     the rest   sealed: the client's public key (65 bytes), the
///                signature (64), and the report as JSON
public enum ProgressFile {
    public enum Failure: Error, Equatable, Sendable {
        case unreadable, newer, notForYou

        public var message: String {
            switch self {
            case .unreadable: return "This progress file is damaged or was not made by Aegis. Ask for it to be sent again."
            case .newer: return "This progress file comes from a newer version of the app. Update this one, then open it again."
            case .notForYou: return "This progress file was made for another trainer, or for a key you no longer have. Send your client the programme again to start afresh."
            }
        }
    }

    /// A file that opened: who signed it, and what it says.
    public struct Opened: Equatable, Sendable {
        public var client: ClientID
        public var report: ProgressReport
    }

    private static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    private static let info = Data("aegis progress 1".utf8)
    private static let head = ProgressMark.magic.count + 1 + 16 + 8

    // MARK: Making

    /// The file of a report. When all of it does not fit, the oldest
    /// sessions stay out and the report says from which day it counts.
    public static func seal(
        _ report: ProgressReport, from signer: P256.Signing.PrivateKey, to trainer: Data, limit: Int = ProgressMark.longestFile
    ) throws -> Data {
        let key = try P256.KeyAgreement.PublicKey(x963Representation: trainer)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var report = report
        var text = try encoder.encode(report)
        while text.count > limit - 1024, report.sessions.count > 1 {
            let day = report.sessions[max(report.sessions.count / 10, 1)].day
            // Whole days go, so that the trainer's side can tell what an
            // earlier file said that this one does not repeat.
            let kept = report.sessions.filter { $0.day >= day }
            report.sessions = kept.count < report.sessions.count ? kept : Array(kept.filter { $0.day > day })
            report.from = report.sessions.first?.day ?? report.made
            text = try encoder.encode(report)
        }
        var out = ProgressMark.magic + Data([ProgressMark.version])
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        out += salt + mark(trainer, salt)
        let signature = try signer.signature(for: signed(text, for: trainer)).rawRepresentation
        var sender = try HPKE.Sender(recipientKey: key, ciphersuite: suite, info: info)
        let sealed = try sender.seal(signer.publicKey.x963Representation + signature + text, authenticating: out)
        return out + sender.encapsulatedKey + sealed
    }

    // MARK: Opening

    public static func open(_ data: Data, with key: P256.KeyAgreement.PrivateKey) throws -> Opened {
        // Counted from 0, whatever it was cut from.
        let data = Data(data)
        guard data.count <= ProgressMark.longestFile, data.starts(with: ProgressMark.magic), data.count > ProgressMark.magic.count
        else { throw Failure.unreadable }
        guard data[ProgressMark.magic.count] == ProgressMark.version else {
            throw data[ProgressMark.magic.count] > ProgressMark.version ? Failure.newer : Failure.unreadable
        }
        guard data.count > head + 65 + 16 + 65 + 64 else { throw Failure.unreadable }
        let trainer = key.publicKey.x963Representation
        let outside = data.prefix(head)
        guard Data(outside.suffix(8)) == mark(trainer, Data(outside.suffix(24).prefix(16))) else { throw Failure.notForYou }
        guard var recipient = try? HPKE.Recipient(
                privateKey: key, ciphersuite: suite, info: info, encapsulatedKey: Data(data.dropFirst(head).prefix(65))),
              let plain = try? recipient.open(Data(data.dropFirst(head + 65)), authenticating: outside), plain.count > 129
        else { throw Failure.unreadable }
        let (name, signature, text) = (Data(plain.prefix(65)), Data(plain.dropFirst(65).prefix(64)), Data(plain.dropFirst(129)))
        guard let client = try? P256.Signing.PublicKey(x963Representation: name),
              let proof = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              client.isValidSignature(proof, for: signed(text, for: trainer)),
              let report = ProgressReport.read(text)
        else { throw Failure.unreadable }
        return Opened(client: ClientID(publicKey: name), report: report)
    }

    /// The trainer is in what is signed: a file one trainer opened cannot
    /// be sealed again for another as if the client had sent it there.
    private static func signed(_ text: Data, for trainer: Data) -> Data { info + trainer + text }

    private static func mark(_ key: Data, _ salt: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: salt, using: SymmetricKey(data: key))).prefix(8)
    }

    /// Reads a file that was opened from outside the app. The system's
    /// copy of it, in this app's Inbox, is deleted.
    public static func read(_ url: URL) -> Result<Data, Failure> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= ProgressMark.longestFile,
              let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        return .success(data)
    }
}
