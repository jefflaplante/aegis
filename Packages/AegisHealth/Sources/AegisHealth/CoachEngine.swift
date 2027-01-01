import Foundation
import Security
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// The coach's conversations as the app reaches them: `CoachHost` in the Go
/// library, or a test's own.
protocol CoachEngine: Sendable {
    func open(_ request: Data) async -> Data
    /// What the app has of the client a conversation is about.
    func tell(_ handle: Int64, client: Data) async -> Data
    func send(_ handle: Int64, text: String, photo: Data?, now: String) async -> Data
    func next(_ handle: Int64, wait: TimeInterval) async -> Data
    func decide(_ handle: Int64, item: String, accept: Bool) async -> Data
    func undo(_ handle: Int64, item: String) async -> Data
    func stop(_ handle: Int64) async -> Data
    func close(_ handle: Int64) async
    func list(_ folder: String) async -> Data
    func delete(_ folder: String, id: String) async -> Data
    func testKey(_ key: String, model: String, base: String) async -> Data
}

#if canImport(AegisPlugins)
struct GoCoach: CoachEngine {
    func open(_ request: Data) async -> Data { await CoachHost.open(request) }
    func tell(_ handle: Int64, client: Data) async -> Data { await CoachHost.tell(handle, client: client) }
    func send(_ handle: Int64, text: String, photo: Data?, now: String) async -> Data {
        await CoachHost.send(handle, text: text, photo: photo, now: now)
    }
    func next(_ handle: Int64, wait: TimeInterval) async -> Data { await CoachHost.next(handle, wait: wait) }
    func decide(_ handle: Int64, item: String, accept: Bool) async -> Data { await CoachHost.decide(handle, item: item, accept: accept) }
    func undo(_ handle: Int64, item: String) async -> Data { await CoachHost.undo(handle, item: item) }
    func stop(_ handle: Int64) async -> Data { await CoachHost.stop(handle) }
    func close(_ handle: Int64) async { await CoachHost.close(handle) }
    func list(_ folder: String) async -> Data { await CoachHost.list(folder) }
    func delete(_ folder: String, id: String) async -> Data { await CoachHost.delete(folder, id: id) }
    func testKey(_ key: String, model: String, base: String) async -> Data { await CoachHost.testKey(key, model: model, base: base) }
}
#endif

/// Where the owner's Anthropic key is kept.
protocol CoachKeyStore: Sendable {
    func read() -> String?
    /// Nil removes it. False when the store did not take it.
    @discardableResult func write(_ key: String?) -> Bool
}

/// The Keychain: this device only, never synced, and readable only while
/// the device is unlocked.
struct KeychainCoachKey: CoachKeyStore {
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.aegis.health.coach",
         kSecAttrAccount as String: "anthropic-api-key"]
    }

    func read() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ key: String?) -> Bool {
        let gone = SecItemDelete(item as CFDictionary)
        guard let key, !key.isEmpty else { return gone == errSecSuccess || gone == errSecItemNotFound }
        var new = item
        new[kSecValueData as String] = Data(key.utf8)
        new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        new[kSecAttrSynchronizable as String] = false
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: What the library answers

/// One thing in the chat (coach_store.go's item).
struct CoachItem: Decodable, Equatable, Identifiable, Sendable {
    enum Kind: String, Decodable, Sendable { case you, coach, tool, card, note }
    struct Undo: Decodable, Equatable, Sendable {
        var name: String
        var to_rev: Int
        var done: Bool?
    }

    var id: String
    var kind: Kind
    var text: String
    /// The file of a photo sent with it, in the conversations' folder.
    var photo: String?
    var plugin: String?
    var failed: Bool?
    var lines: [String]?
    /// A card's: waiting, accepted, declined or failed.
    var state: String?
    var undo: Undo?
}

struct CoachUse: Decodable, Equatable, Sendable {
    var input = 0
    var cache_read = 0
    var cache_write = 0
    var output = 0
    var usd = 0.0

    var tokens: Int { input + cache_read + cache_write + output }

    /// The tokens, and about what they cost.
    var words: String {
        "\(tokens.formatted(.number.locale(Locale(identifier: "en_US")))) tokens, \(cost)"
    }

    var cost: String {
        usd < 0.01 ? "under $0.01" : "about $" + String(format: "%.2f", usd)
    }
}

struct CoachTalk: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var updated: String
    var used: CoachUse

    /// Go writes fractions of a second as long as they are.
    var when: Date? {
        ISO8601DateFormatter().date(from: updated.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
    }
}

struct CoachEvent: Decodable, Sendable {
    var type: String
    var item: CoachItem?
    var id: String?
    var text: String?
    var state: String?
    var plugin: String?
    var changed: [String]?
    /// A day of a client's program the trainer accepted.
    var program: String?
    var used: CoachUse?
}

struct CoachAnswer: Decodable, Sendable {
    var ok: Bool
    var error: String?
    var handle: Int64?
    var id: String?
    var model: String?
    var items: [CoachItem]?
    var used: CoachUse?
    var state: String?
    var talks: [CoachTalk]?

    static func read(_ data: Data) -> CoachAnswer {
        (try? JSONDecoder().decode(CoachAnswer.self, from: data)) ?? CoachAnswer(ok: false, error: "The app could not read its own answer.")
    }
}
