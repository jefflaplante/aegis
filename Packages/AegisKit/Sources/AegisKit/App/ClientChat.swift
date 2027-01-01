import AegisCore
import AegisTraining
import Foundation

/// A conversation about one client. It is the gateway's: the app sends
/// what the trainer writes, shows what comes back, and makes a suggested
/// change in the client's program when the trainer wants it. It is no
/// thread of the owner's, and nothing of the owner's is in it.
@MainActor
final class ClientChat: ObservableObject {
    @Published private(set) var items: [ClientTalkView.Item] = []
    /// idle, sending, thinking, or stuck (Try again goes on).
    @Published private(set) var state = "idle"
    @Published private(set) var cost = 0.0
    @Published private(set) var talks: [ClientTalk]?
    @Published var problem: String?

    /// It never changes: another client's is another chat.
    let clientID: String
    private let desk: TrainerModel
    private let server: ClientTalks
    private let pause: UInt64
    private(set) var talk = ""
    private var rev = 0
    private var following: Task<Void, Never>?

    init(_ clientID: String, desk: TrainerModel, server: ClientTalks, pause: UInt64 = 2_000_000_000) {
        (self.clientID, self.desk, self.server, self.pause) = (clientID, desk, server, pause)
    }

    var name: String { desk.client(clientID)?.title ?? "The client" }
    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
    var busy: Bool { state == "thinking" || state == "sending" }

    func loadTalks() async {
        do {
            talks = try await server.list(clientID)
        } catch {
            problem = said(error)
        }
    }

    /// Opens one that is kept, or with "" a new one.
    func open(_ id: String = "") async {
        close()
        (talk, rev, items, cost, state, problem) = (id, 0, [], 0, "idle", nil)
        guard !id.isEmpty else { return }
        do {
            take(try await server.next(clientID, id, since: 0, wait: 0), of: id)
        } catch {
            problem = said(error)
        }
    }

    /// False: it was not sent, and `problem` says why.
    @discardableResult
    func send(_ text: String) async -> Bool {
        guard !busy, desk.client(clientID) != nil else { return false }
        let before = state
        state = "sending"
        problem = nil
        // What the assistant reads is what the server has: this device's
        // last changes go first.
        guard await desk.syncWithServer(all: false), let about = desk.standing(of: clientID) else {
            problem = "Not sent: the server does not have the latest of \(firstName)'s training. \(desk.server.problem ?? "")"
            state = before
            return false
        }
        let id = talk
        do {
            let view = try await server.send(clientID, id, .init(text: text, about: about, now: Self.now()))
            // Another one was opened meanwhile.
            guard talk == id else { return true }
            talk = view.id
            take(view, of: view.id)
            return true
        } catch {
            if talk == id {
                problem = said(error)
                state = before
            }
            return false
        }
    }

    func tryAgain() async { await send("") }

    func stop() async {
        do { try await server.stop(clientID, talk) } catch { problem = said(error) }
    }

    /// What a card would change, in the program as it is now.
    func lines(_ card: ClientTalkView.Item) -> [String] {
        if card.state != "waiting" { return card.lines ?? [] }
        return program(card).flatMap { desk.suggested($0, for: clientID) } ?? []
    }

    private func program(_ card: ClientTalkView.Item) -> Data? { card.program.flatMap { try? JSONEncoder().encode($0) } }

    /// The change is made here, and then the conversation is told.
    func decide(_ card: ClientTalkView.Item, accept: Bool) async {
        guard card.state == "waiting", let at = items.firstIndex(where: { $0.id == card.id }), items[at].state == "waiting" else { return }
        let lines = lines(card)
        var state = "declined"
        if accept { state = program(card).map { desk.take($0, for: clientID) } == true ? "accepted" : "failed" }
        (items[at].state, items[at].lines) = (state, lines)
        problem = state == "failed" ? "The change could not be saved in the program." : nil
        do {
            try await server.decide(clientID, talk, card: card.id, state: state, lines: lines)
        } catch {
            problem = "\(state == "accepted" ? "The program is changed, but the" : "The") conversation does not know it. \(said(error))"
        }
    }

    func delete(_ id: String) async {
        do {
            if id == talk { close() }
            try await server.delete(clientID, id)
            talks?.removeAll { $0.id == id }
            if id == talk { await open() }
        } catch {
            problem = said(error)
        }
    }

    func close() {
        following?.cancel()
        following = nil
    }

    private func take(_ view: ClientTalkView, of id: String) {
        guard id == talk, view.rev >= rev else { return }
        for item in view.items {
            if let at = items.firstIndex(where: { $0.id == item.id }) { items[at] = item } else { items.append(item) }
        }
        rev = view.rev
        cost = view.cost_usd ?? cost
        state = view.state
        if state == "thinking", following == nil { follow(id) }
    }

    /// Asks for what is new for as long as an answer is being written. A
    /// network that is gone for a while loses nothing of it.
    private func follow(_ id: String) {
        following = Task { [weak self, server, clientID, pause] in
            var missed = 0
            while !Task.isCancelled {
                guard let since = self?.rev, self?.state == "thinking" else { break }
                do {
                    let view = try await server.next(clientID, id, since: since, wait: 20)
                    missed = 0
                    guard !Task.isCancelled else { return }
                    self?.take(view, of: id)
                } catch {
                    missed += 1
                    guard !Task.isCancelled else { return }
                    if missed == 5 || (error as? SyncTransportError) == .noPlugin {
                        self?.problem = self?.said(error)
                        self?.state = "stuck"
                        break
                    }
                    try? await Task.sleep(nanoseconds: pause)
                }
            }
            if !Task.isCancelled { self?.following = nil }
        }
    }

    private func said(_ error: Error) -> String {
        switch error as? SyncTransportError {
        case .noPlugin?: return "This conversation is no longer on the server."
        case .refused(let why)?: return why.prefix(1).uppercased() + why.dropFirst() + (why.hasSuffix(".") ? "" : ".")
        case let error?: return error.message
        case nil: return "That did not work."
        }
    }

    /// The date and time as the assistant is told them.
    static func now(_ date: Date = Date(), zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        return "\(format.string(from: date)), \(zone.identifier)"
    }
}
