import AegisCore
import Foundation

extension FoodModel {
    /// A label that was looked up or read, or why not.
    enum LabelResult: Equatable, Sendable {
        case label(SupplementLabel, existing: String?)
        /// `existing` is the owner's supplement with this barcode.
        case notFound(existing: String?)
        /// It could not be asked, in words.
        case failed(String)
    }

    static var offline: String {
        HostApp.words("The gateway cannot be reached, so this could not be looked up.", local: "This could not be looked up. That needs the internet.")
    }

    func lookUp(supplement code: String) async -> LabelResult {
        guard let sync = syncer else { return .failed(Self.offline) }
        do {
            let answer = try await sync.supplement(barcode: code)
            let existing = answer.existing.flatMap { snapshot.supplementsByID[$0] != nil ? $0 : nil }
            guard answer.found, let label = answer.label else { return .notFound(existing: existing) }
            return .label(label, existing: existing)
        } catch FoodSyncError.refused(let reason) {
            return .failed(reason)
        } catch {
            return .failed(Self.offline)
        }
    }

    /// The figures of a panel read off a photo.
    func read(_ panel: Panel) async -> LabelResult {
        guard let sync = syncer else {
            return .failed(HostApp.words("The gateway cannot be reached. It turns the label into figures, so try again when it can, or type them in.", local: "The label could not be turned into figures. Type them in."))
        }
        do {
            var label = try await sync.label(rows: panel.rows)
            label.take(panel, on: today)
            return .label(label, existing: nil)
        } catch FoodSyncError.refused(let reason) {
            return .failed(reason)
        } catch {
            return .failed(Self.offline)
        }
    }

    /// Takes the change the assistant proposed (or its new supplement as
    /// it stands), or drops the change.
    func decide(_ supplement: Supplement, accept: Bool) {
        write {
            try store.queue(action: accept ? "supplement_confirm" : "supplement_drop_change", args: ["id": supplement.id], now: now())
            try store.decide(supplement.id, accept: accept, now: now(), today: today)
        }
        Task { await rescheduleReminders() }
        syncSoon()
    }
}
