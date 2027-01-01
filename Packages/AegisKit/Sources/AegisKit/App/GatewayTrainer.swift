import AegisCore
import AegisTraining
import Foundation
import os

/// The trainer's clients on the gateway (Conduit's docs/trainer.md): their
/// training in the reps plugin, each in a store of their own, and the
/// conversations about them. It goes the way the Training pane's own sync
/// goes.
struct GatewayTrainer: TrainerServer {
    /// Whose clients they are.
    let person: RecordsPerson
    static let path = "api/trainer"
    static let log = Logger(subsystem: "dev.aegis.client", category: "trainer")

    func offer() async throws -> TrainerOffer {
        do {
            return try await read(TrainerOffer.self, .init(method: "GET", path: Self.path))
        } catch SyncTransportError.noPlugin {
            return TrainerOffer(available: false, why: "Conduit on the server is too old to keep clients")
        } catch SyncTransportError.notAllowed {
            return TrainerOffer(available: false, why: "only the owner's devices may keep clients there")
        }
    }

    func sync(_ body: Data) async throws -> Data { try await send(.init(body: body, path: Self.path + "/sync", timeout: 30)) }

    func wipe(store: String) async throws {
        _ = try await send(.init(body: try JSONEncoder().encode(["store": store]), path: Self.path + "/wipe", timeout: 30))
    }

    func send(_ call: GatewayIngest.Call) async throws -> Data {
        do {
            return try await GatewayIngest.send(call, for: .training, of: person, log: Self.log, tooLargeApart: true).data
        } catch is GatewayIngest.TooLarge {
            throw SyncTransportError.tooLarge
        } catch let error as HealthUploadError {
            throw SyncTransportError(error)
        }
    }

    func read<T: Decodable>(_ type: T.Type, _ call: GatewayIngest.Call) async throws -> T {
        guard let answer = try? JSONDecoder().decode(type, from: try await send(call)) else {
            throw SyncTransportError.unreachable("the answer could not be read")
        }
        return answer
    }
}

/// The conversations about one client, as the gateway keeps them.
protocol ClientTalks: Sendable {
    func list(_ client: String) async throws -> [ClientTalk]
    /// "" begins one. An empty text goes on with an answer that broke off.
    func send(_ client: String, _ talk: String, _ message: ClientMessage) async throws -> ClientTalkView
    /// What changed after `since`, once something has.
    func next(_ client: String, _ talk: String, since: Int, wait: Int) async throws -> ClientTalkView
    func stop(_ client: String, _ talk: String) async throws
    func decide(_ client: String, _ talk: String, card: String, state: String, lines: [String]) async throws
    func delete(_ client: String, _ talk: String) async throws
}

struct ClientMessage: Encodable, Equatable, Sendable {
    var text: String
    /// Where their program stands.
    var about: String
    var now: String
}

struct ClientTalk: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var updated: String
    var cost_usd: Double?

    var when: Date? { TrainingTime.date(updated) }
}

struct ClientTalkView: Decodable, Equatable, Sendable {
    struct Item: Decodable, Equatable, Identifiable, Sendable {
        enum Kind: String, Decodable, Sendable { case you, coach, tool, card, note }

        var id: String
        var kind: Kind
        var text: String
        var failed: Bool?
        /// A card's: waiting, accepted, declined or failed.
        var state: String?
        var lines: [String]?
        /// A card's: the days it is about, as an answer to a sync has them.
        var program: JSONValue?
    }

    var id: String
    var rev: Int
    var state: String
    var cost_usd: Double?
    var items: [Item]
}

extension GatewayTrainer: ClientTalks {
    private func path(_ client: String, _ rest: String...) -> String { ([Self.path, "clients", client, "talks"] + rest).joined(separator: "/") }

    func list(_ client: String) async throws -> [ClientTalk] {
        struct Answer: Decodable { var talks: [ClientTalk]? }
        return try await read(Answer.self, .init(method: "GET", path: path(client))).talks ?? []
    }

    func send(_ client: String, _ talk: String, _ message: ClientMessage) async throws -> ClientTalkView {
        try await read(ClientTalkView.self, .init(
            body: try JSONEncoder().encode(message), path: talk.isEmpty ? path(client) : path(client, talk), timeout: 30))
    }

    func next(_ client: String, _ talk: String, since: Int, wait: Int) async throws -> ClientTalkView {
        try await read(ClientTalkView.self, .init(
            method: "GET", path: path(client, talk), query: [.init(name: "since", value: "\(since)"), .init(name: "wait", value: "\(wait)")],
            timeout: TimeInterval(wait + 15)))
    }

    func stop(_ client: String, _ talk: String) async throws { _ = try await send(.init(body: Data("{}".utf8), path: path(client, talk, "stop"))) }

    func decide(_ client: String, _ talk: String, card: String, state: String, lines: [String]) async throws {
        let body = JSONValue.object(["state": .string(state), "lines": .array(lines.map { .string($0) })])
        _ = try await send(.init(body: try JSONEncoder().encode(body), path: path(client, talk, "cards", card)))
    }

    func delete(_ client: String, _ talk: String) async throws { _ = try await send(.init(method: "DELETE", path: path(client, talk))) }
}
