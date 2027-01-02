import AegisCore
import AegisHouse
import Foundation

/// The house view's own state, apart from `AppModel` so that a moved device
/// redraws the house and nothing else. The plan is held in memory only.
@MainActor
public final class HouseHub: ObservableObject {
    /// A house as far as it is known here.
    struct House {
        var contents = HouseContents()
        /// The model and the tag of the plan it was made from.
        var model: HouseModel?
        var tag: String?
        var problem: String?
        /// The next `house_state` follows a reconnect.
        var fresh = true
        var asked: String?
        var loading: Task<Void, Never>?
    }

    /// The gateway serves houses to this connection.
    @Published var offered = false
    /// What is shown is the present: connected, or the demo.
    @Published var live = false
    @Published var houses: [String: House] = [:]
    /// The house open over the window.
    @Published var open: HouseSpec?
    @Published var notice: String?
    /// The picker: devices not in the house, and whether there are more.
    @Published var candidates: [HouseCandidate] = []
    @Published var candidatesMore = false
    @Published var searching = false
    /// What each change made undone, latest last.
    @Published var undo: [Undo] = []

    struct Undo: Equatable {
        var house: String, entity: String
        var before: HousePlaced?
    }

    /// The houses a view on screen has asked for.
    var wanted: Set<String> = []
    var search: (id: String, query: String, adds: Bool)?
    /// Request ids of changes, with what was there before.
    var changes: [String: (undo: Undo, isUndo: Bool)] = [:]
    var source: Int?

    public init() {}

    func update(_ id: String, _ change: (inout House) -> Void) {
        var house = houses[id] ?? House()
        change(&house)
        houses[id] = house
    }

    /// Another gateway or token: nothing of the last one stays.
    func belongs(to next: Int) {
        guard source != next else { return }
        if source != nil { forget() }
        source = next
    }

    func forget() {
        houses.values.forEach { $0.loading?.cancel() }
        houses = [:]
        candidates = []
        changes = [:]
        undo = []
        search = nil
        searching = false
        notice = nil
        open = nil
    }
}

extension AppModel {
    /// How long a change may wait for its answer.
    static let houseAnswerTimeout: UInt64 = 10_000_000_000

    // MARK: Connection

    func houseSupportChanged() {
        guard !demoMode else { return }
        var hasher = Hasher()
        // The configured address: the route to it may change.
        hasher.combine(mediaAPI.map { _ in settings.endpoint.baseURL })
        hasher.combine(mediaAPI?.token)
        houseHub.belongs(to: hasher.finalize())
        let offered = connection == .online && gatewaySupports?.contains(Capability.houseV1) == true
        let was = houseHub.offered && houseHub.live
        if houseHub.offered != offered { houseHub.offered = offered }
        if houseHub.live != offered { houseHub.live = offered }
        if offered, !was { houseHub.wanted.forEach(askHouse) }
        // Taken away while connected (the owner stopped sharing): what was
        // shown goes with it.
        if !offered, connection == .online, !houseHub.houses.isEmpty { houseHub.forget() }
    }

    func houseWentOffline() {
        guard !demoMode else { return }
        if houseHub.live { houseHub.live = false }
        for id in houseHub.houses.keys {
            houseHub.update(id) {
                $0.contents.offline()
                $0.fresh = true
                $0.asked = nil
            }
        }
        houseHub.changes = [:]
        if houseHub.search != nil {
            houseHub.search = nil
            houseHub.searching = false
        }
    }

    /// A house came on screen.
    func needHouse(_ id: String) {
        guard HouseSpec.isValid(id) else { return }
        houseHub.wanted.insert(id)
        if houseHub.live, houseHub.houses[id]?.contents.state == nil { askHouse(id) }
    }

    private func askHouse(_ id: String) {
        guard !demoMode, houseHub.live, houseHub.houses[id]?.asked == nil else { return }
        let request = "house_\(UUID().uuidString)"
        houseHub.update(id) { $0.asked = request }
        sendHouse(HouseGetOut(requestID: request, house: id))
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.houseAnswerTimeout)
            guard let self, self.houseHub.houses[id]?.asked == request else { return }
            self.houseHub.update(id) {
                $0.asked = nil
                if $0.contents.state == nil { $0.problem = "No answer from the gateway." }
            }
        }
    }

    func retryHouse(_ id: String) {
        houseHub.update(id) { $0.problem = nil }
        if let tag = houseHub.houses[id]?.contents.state?.plan { loadHousePlan(id, tag: tag) } else { askHouse(id) }
    }

    private func sendHouse<Frame: Encodable & Sendable>(_ frame: Frame) {
        Task { [gateway] in try? await gateway?.send(frame) }
    }

    // MARK: Frames

    /// True: the frame was about a house.
    func houseTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .houseState(let state): houseState(state)
        case .houseChanged(let change):
            // Nobody asked for this house here, so nothing depends on it.
            guard houseHub.houses[change.house]?.contents.state != nil else { return true }
            var whole = true
            houseHub.update(change.house) { whole = $0.contents.take(change) }
            if !whole { askHouse(change.house) }
        case .houseResult(let result): houseResult(result)
        case .houseEntities(let list):
            guard let search = houseHub.search, search.id == list.requestID else { return true }
            houseHub.candidates = search.adds ? houseHub.candidates + list.entities : list.entities
            houseHub.candidatesMore = list.more
            houseHub.searching = false
            houseHub.search = nil
        default: return false
        }
        return true
    }

    private func houseState(_ state: HouseStateIn) {
        guard HouseSpec.isValid(state.house) else { return }
        houseHub.update(state.house) {
            if $0.fresh { $0.contents.restart(state) } else { $0.contents.take(state) }
            $0.fresh = false
            $0.asked = nil
            if state.plan == nil {
                $0.loading?.cancel()
                ($0.model, $0.tag, $0.problem) = (nil, nil, nil)
            }
        }
        if let tag = state.plan { loadHousePlan(state.house, tag: tag) }
    }

    private func loadHousePlan(_ id: String, tag: String) {
        guard houseHub.houses[id]?.tag != tag, let api = mediaAPI else { return }
        houseHub.houses[id]?.loading?.cancel()
        let source = houseHub.source
        let task = Task { [weak self] in
            var made: HouseModel?, problem: String?
            do {
                let data = try await api.housePlan(id)
                let plan = try await Task.detached(priority: .userInitiated) { try HousePlan(data: data) }.value
                made = await HouseModelCache.shared.model(plan)
            } catch is CancellationError {
                return
            } catch MediaAPIError.http(let code) where code == 404 || code == 403 {
                problem = "The gateway does not share this plan."
            } catch is MediaAPIError {
                problem = "The plan could not be loaded."
            } catch let error as URLError {
                if error.code == .cancelled { return }
                problem = "The plan could not be loaded."
            } catch {
                problem = "This plan cannot be drawn by this version of the app."
            }
            guard let self, !Task.isCancelled, self.houseHub.source == source,
                  self.houseHub.houses[id]?.contents.state?.plan == tag else { return }
            self.houseHub.update(id) {
                if let made { ($0.model, $0.tag) = (made, tag) }
                $0.problem = problem
                $0.loading = nil
            }
        }
        houseHub.update(id) {
            $0.problem = nil
            $0.loading = task
        }
    }

    private func houseResult(_ result: HouseResultIn) {
        if houseHub.search?.id == result.requestID {
            houseHub.search = nil
            houseHub.searching = false
            houseHub.notice = result.notice
            return
        }
        for (id, house) in houseHub.houses {
            if house.asked == result.requestID {
                houseHub.update(id) {
                    $0.asked = nil
                    $0.problem = result.notice
                }
                return
            }
            guard house.contents.pending.contains(where: { $0.requestID == result.requestID }) else { continue }
            var gap = false
            houseHub.update(id) { gap = $0.contents.take(result)?.gap ?? false }
            let change = houseHub.changes.removeValue(forKey: result.requestID)
            if result.ok {
                if let change, !change.isUndo { houseHub.undo = Array((houseHub.undo + [change.undo]).suffix(50)) }
            } else {
                houseHub.notice = result.notice
            }
            if gap { askHouse(id) }
            return
        }
    }

    // MARK: Changes

    /// Puts a device somewhere, moves it, or (nil) takes it out of the house.
    func changeHouse(_ id: String, entity: String, to placed: HousePlaced?) {
        changeHouse(id, entity: entity, to: placed, isUndo: false)
    }

    private func changeHouse(_ id: String, entity: String, to placed: HousePlaced?, isUndo: Bool) {
        guard houseHub.live, let house = houseHub.houses[id], house.contents.state?.editable == true else { return }
        let before = house.contents.placed(entity)
        var placed = placed
        // Left out, the gateway would keep what is being taken back.
        if isUndo, placed != nil, placed?.shows == nil, before?.shows != nil { placed?.shows = HousePlaced.showsLight }
        if isUndo, placed != nil, placed?.doorCamera == nil, before?.doorCamera != nil { placed?.doorCamera = HousePlaced.doorCameraAuto }
        guard before != placed else { return }
        houseHub.notice = nil
        let request = "house_\(UUID().uuidString)"
        houseHub.update(id) { $0.contents.send(.init(requestID: request, entity: entity, placed: placed)) }
        houseHub.changes[request] = (.init(house: id, entity: entity, before: before), isUndo)
        if placed != nil { houseHub.candidates.removeAll { $0.id == entity } }
        if demoMode {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let self else { return }
                let rev = (self.houseHub.houses[id]?.contents.state?.rev ?? 0) + 1
                self.houseResult(HouseResultIn(requestID: request, ok: true, house: id, rev: rev, placed: placed))
            }
            return
        }
        if let placed {
            sendHouse(HousePlaceOut(requestID: request, house: id, placed: placed))
        } else {
            sendHouse(HouseUnplaceOut(requestID: request, house: id, entity: entity))
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.houseAnswerTimeout)
            guard let self, self.houseHub.changes[request] != nil else { return }
            // It may have arrived all the same: ask what is so.
            self.houseResult(HouseResultIn(requestID: request, ok: false, message: "No answer from the gateway."))
            self.askHouse(id)
        }
    }

    func undoHouse(_ id: String) {
        guard let at = houseHub.undo.lastIndex(where: { $0.house == id }) else { return }
        let last = houseHub.undo.remove(at: at)
        changeHouse(id, entity: last.entity, to: last.before, isUndo: true)
    }

    /// Fills the picker; `more`: the next page.
    func searchHouse(_ id: String, query: String, more: Bool = false) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if demoMode {
            houseHub.candidates = DemoHouse.candidates(query, placed: houseHub.houses[id]?.contents.placements ?? [])
            houseHub.candidatesMore = false
            return
        }
        guard houseHub.live else { return }
        let request = "house_\(UUID().uuidString)"
        houseHub.search = (request, query, more)
        houseHub.searching = true
        sendHouse(HouseEntitiesOut(
            requestID: request, house: id, query: query.isEmpty ? nil : query, after: more ? houseHub.candidates.last?.id : nil))
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.houseAnswerTimeout)
            guard let self, self.houseHub.search?.id == request else { return }
            self.houseHub.search = nil
            self.houseHub.searching = false
            self.houseHub.notice = "No answer from the gateway."
        }
    }
}
