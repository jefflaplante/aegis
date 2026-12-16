import AegisCore
import AegisFood
import Foundation
#if os(iOS) && canImport(HealthKit)
import HealthKit
#endif

/// The "Food and supplements" switch on the Health sync screen. Off until
/// the owner turns it on; turning it on is the only time the app asks to
/// write to Apple Health.
@MainActor
public final class FoodHealthLink: ObservableObject {
    public static let shared = FoodHealthLink()
    static let defaultsKey = "aegis.food.health.v1"

    @Published public private(set) var enabled = UserDefaults.standard.bool(forKey: FoodHealthLink.defaultsKey)

    /// As saved, for code that is not on the main actor.
    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    /// `demo`: the switch moves and nothing else happens.
    public func setEnabled(_ on: Bool, demo: Bool) {
        enabled = on
        guard !demo else { return }
        UserDefaults.standard.set(on, forKey: Self.defaultsKey)
        #if os(iOS) && canImport(HealthKit)
        guard on else { return }
        Task {
            await FoodHealthKit.authorize()
            await FoodHealthKit.refresh()
        }
        #endif
    }
}

#if os(iOS) && canImport(HealthKit)
/// Apple Health for the food log. Written: the nutrients of what is logged
/// here, one sample for each, tagged with the entry's or dose's id. Read:
/// vitamin and mineral amounts other apps wrote, body weight and the
/// waist. Nothing
/// is read from or written to Apple's Medications.
enum FoodHealthKit {
    /// On every sample this app writes: the entry or dose it came from.
    /// (Not HKMetadataKeyExternalUUID: that names one object, and one id
    /// here covers a sample for each nutrient.)
    static let idKey = "dev.aegis.food.id"
    /// How far back the first read of what other apps wrote goes: as far
    /// as the phone keeps a food log.
    static let firstReadDays = FoodStore.keepDays

    struct Kind {
        var key: String
        var unitName: String
        var micro: Bool
        var type: HKQuantityType
        var unit: HKUnit
    }

    static let identifiers: [String: HKQuantityTypeIdentifier] = [
        "kcal": .dietaryEnergyConsumed, "protein": .dietaryProtein, "carbs": .dietaryCarbohydrates,
        "fat": .dietaryFatTotal, "fiber": .dietaryFiber, "sugar": .dietarySugar, "sat_fat": .dietaryFatSaturated,
        "mono_fat": .dietaryFatMonounsaturated, "poly_fat": .dietaryFatPolyunsaturated,
        "cholesterol": .dietaryCholesterol, "caffeine": .dietaryCaffeine, "water": .dietaryWater,
        "sodium": .dietarySodium, "potassium": .dietaryPotassium, "calcium": .dietaryCalcium, "iron": .dietaryIron,
        "magnesium": .dietaryMagnesium, "phosphorus": .dietaryPhosphorus, "zinc": .dietaryZinc,
        "copper": .dietaryCopper, "manganese": .dietaryManganese, "selenium": .dietarySelenium,
        "iodine": .dietaryIodine, "chromium": .dietaryChromium, "molybdenum": .dietaryMolybdenum,
        "chloride": .dietaryChloride, "vitamin_a": .dietaryVitaminA, "vitamin_c": .dietaryVitaminC,
        "vitamin_d": .dietaryVitaminD, "vitamin_e": .dietaryVitaminE, "vitamin_k": .dietaryVitaminK,
        "thiamin": .dietaryThiamin, "riboflavin": .dietaryRiboflavin, "niacin": .dietaryNiacin,
        "vitamin_b6": .dietaryVitaminB6, "folate": .dietaryFolate, "vitamin_b12": .dietaryVitaminB12,
        "biotin": .dietaryBiotin, "pantothenic_acid": .dietaryPantothenicAcid,
    ]

    /// fuel's unit names, as HealthKit's.
    static func unit(_ name: String) -> HKUnit? {
        switch name {
        case "g": return .gram()
        case "mg": return .gramUnit(with: .milli)
        case "ug": return .gramUnit(with: .micro)
        case "ml": return .literUnit(with: .milli)
        case "kcal": return .kilocalorie()
        default: return nil
        }
    }

    /// Every nutrient fuel knows that Health has a dietary type for.
    static let kinds: [Kind] = NutrientInfo.all.compactMap { info in
        guard let identifier = identifiers[info.key], let unit = unit(info.unit) else { return nil }
        return Kind(key: info.key, unitName: info.unit, micro: info.micro, type: HKQuantityType(identifier), unit: unit)
    }

    static let weightType = HKQuantityType(.bodyMass)
    static let waistType = HKQuantityType(.waistCircumference)

    static let health: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil

    /// The iOS sheet for writing the dietary types and reading the vitamin
    /// and mineral ones, body weight and waist. Only ever called from the
    /// switch.
    static func authorize() async {
        guard let health else { return }
        let share = Set<HKSampleType>(kinds.map(\.type))
        let read = Set<HKObjectType>(kinds.filter(\.micro).map(\.type) + [weightType, waistType])
        try? await health.requestAuthorization(toShare: share, read: read)
    }

    // MARK: Writing

    static func samples(id: String, at: Date, nutrients: Nutrients, allowed: (HKQuantityType) -> Bool) -> [HKQuantitySample] {
        kinds.compactMap { kind in
            guard let amount = nutrients[kind.key], amount > 0, allowed(kind.type) else { return nil }
            return HKQuantitySample(
                type: kind.type, quantity: HKQuantity(unit: kind.unit, doubleValue: amount), start: at, end: at,
                metadata: [idKey: id])
        }
    }

    // MARK: Reading

    /// Reads what changed in Health since the last time and queues it for
    /// fuel: other apps' vitamins and minerals when the switch is on, and
    /// body weight and waist when it or Health sync's Body category is.
    @MainActor
    static func refresh() async {
        guard let health, !FoodBridge.launchedAsDemo, !HealthSync.shared.demo, !HealthFixture.requested else { return }
        let model = FoodBridge.shared.model
        var queued = 0
        if FoodHealthLink.isOn { queued += await readIntake(into: model.store, health: health) }
        // The weight history is what the trend and the expenditure figure
        // are worked from, so all of it is read, not only what Health
        // sync sends from now on.
        if FoodHealthLink.isOn || HealthSync.shared.status.state.activeCategories.contains(.body) {
            queued += await readBody(.weight, into: model.store, health: health)
            queued += await readBody(.waist, into: model.store, health: health)
        }
        if queued > 0 { model.syncSoon() }
    }

    static func readIntake(into store: FoodStore, health: HKHealthStore, now: Date = Date()) async -> Int {
        let own = Bundle.main.bundleIdentifier
        let start = now.addingTimeInterval(-Double(firstReadDays) * 86_400)
        var queued = 0
        for kind in kinds where kind.micro {
            let key = "hk_anchor_\(kind.key)"
            guard let found = try? await changes(of: kind.type, anchor: anchor(store, key), from: start, health: health)
            else { continue }
            do {
                for sample in found.added {
                    guard let sample = sample as? HKQuantitySample, sample.sourceRevision.source.bundleIdentifier != own
                    else { continue }
                    let id = sample.uuid.uuidString.lowercased()
                    try store.send(.intakeExt, id: id, IntakeExt(
                        id: id, day: FoodTime.day(sample.startDate), nutrient: kind.key,
                        amount: sample.quantity.doubleValue(for: kind.unit), unit: kind.unitName,
                        sourceName: sample.sourceRevision.source.name), now: now)
                    queued += 1
                }
                for gone in found.deleted {
                    let id = gone.uuid.uuidString.lowercased()
                    try store.send(.intakeExt, id: id, IntakeExt(
                        id: id, day: FoodTime.day(now), nutrient: kind.key, amount: 0, unit: kind.unitName,
                        sourceName: "", deleted: true), now: now)
                    queued += 1
                }
                // Only once everything read is queued: a failure reads it again.
                try save(found.anchor, store, key)
            } catch {
                continue
            }
        }
        return queued
    }

    /// Body weight or waist: the whole history Health will give the first
    /// time, in pages, then what changed.
    static func readBody(_ kind: HealthBackfill.Kind, into store: FoodStore, health: HKHealthStore, now: Date = Date()) async -> Int {
        let type = kind == .weight ? weightType : waistType
        let unit: HKUnit = kind == .weight ? .gramUnit(with: .kilo) : .meterUnit(with: .centi)
        return await HealthBackfill.run(kind, into: store, now: now) { text, limit in
            let found = try await changes(of: type, anchor: text.flatMap(anchor(text:)), from: nil, limit: limit, health: health)
            return HealthBackfill.Page(
                added: found.added.compactMap { sample in
                    guard let sample = sample as? HKQuantitySample else { return nil }
                    return HealthBackfill.Reading(
                        id: sample.uuid.uuidString, at: sample.startDate, value: sample.quantity.doubleValue(for: unit))
                },
                deleted: found.deleted.map(\.uuid.uuidString),
                anchor: try found.anchor.map(text(of:)))
        }
    }

    private static func anchor(text: String) -> HKQueryAnchor? {
        guard let data = Data(base64Encoded: text) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private static func text(of anchor: HKQueryAnchor) throws -> String {
        try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true).base64EncodedString()
    }

    private static func anchor(_ store: FoodStore, _ key: String) -> HKQueryAnchor? {
        (try? store.text(key)).flatMap { $0 }.flatMap(anchor(text:))
    }

    private static func save(_ anchor: HKQueryAnchor?, _ store: FoodStore, _ key: String) throws {
        guard let anchor else { return }
        try store.setText(key, try text(of: anchor))
    }

    private struct Changes: @unchecked Sendable {
        var added: [HKSample]
        var deleted: [HKDeletedObject]
        var anchor: HKQueryAnchor?
    }

    private static func changes(
        of type: HKSampleType, anchor: HKQueryAnchor?, from start: Date?, limit: Int = HKObjectQueryNoLimit, health: HKHealthStore
    ) async throws -> Changes {
        let predicate = start.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: type, predicate: predicate, anchor: anchor, limit: limit
            ) { _, samples, deleted, next, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: Changes(added: samples ?? [], deleted: deleted ?? [], anchor: next))
            }
            health.execute(query)
        }
    }
}

/// `FoodHealth` on this iPhone. It does nothing while the switch is off,
/// so the food model can always hold one.
struct FoodHealthWriter: FoodHealth {
    let health: HKHealthStore
    private let queue = Serial()

    func write(id: String, at: Date, nutrients: Nutrients) async {
        guard FoodHealthLink.isOn else { return }
        let health = health
        await queue.run {
            await Self.delete(id: id, health: health)
            let samples = FoodHealthKit.samples(id: id, at: at, nutrients: nutrients) {
                health.authorizationStatus(for: $0) == .sharingAuthorized
            }
            guard !samples.isEmpty else { return }
            try? await health.save(samples)
        }
    }

    func remove(id: String) async {
        guard FoodHealthLink.isOn else { return }
        let health = health
        await queue.run { await Self.delete(id: id, health: health) }
    }

    /// Takes out every sample this app wrote under the id, whichever
    /// nutrients it had then.
    private static func delete(id: String, health: HKHealthStore) async {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: FoodHealthKit.idKey, allowedValues: [id])
        await withTaskGroup(of: Void.self) { group in
            for kind in FoodHealthKit.kinds where health.authorizationStatus(for: kind.type) == .sharingAuthorized {
                group.addTask { _ = try? await health.deleteObjects(of: kind.type, predicate: predicate) }
            }
        }
    }

    /// One write at a time, in order: an entry changed twice quickly is
    /// replaced twice, never doubled.
    private actor Serial {
        private var tail: Task<Void, Never>?

        func run(_ work: @escaping @Sendable () async -> Void) async {
            let before = tail
            let next = Task {
                await before?.value
                await work()
            }
            tail = next
            await next.value
        }
    }
}
#endif
