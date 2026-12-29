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
    nonisolated static let defaultsKey = "aegis.food.health.v1"

    @Published public private(set) var enabled = UserDefaults.standard.bool(forKey: FoodHealthLink.defaultsKey)
    /// Each person's own choice: one person's switch must not have the
    /// next one's food written to this phone's Health.
    private var person: RecordsPerson? = .original

    /// As saved, for code that is not on the main actor.
    nonisolated static func isOn(_ person: RecordsPerson) -> Bool {
        person != .nobody && UserDefaults.standard.bool(forKey: person.key(defaultsKey))
    }

    func setPerson(_ person: RecordsPerson?) {
        self.person = person
        enabled = person.map(Self.isOn) ?? false
    }

    /// `demo`: the switch moves and nothing else happens.
    public func setEnabled(_ on: Bool, demo: Bool) {
        guard !demo else {
            enabled = on
            return
        }
        guard let person else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: person.key(Self.defaultsKey))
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
/// here, one sample for each, tagged with the entry's or dose's id, and,
/// for an entry that is a drink, its number of standard drinks. Read:
/// vitamin and mineral amounts other apps wrote, body weight and the
/// waist. Nothing about drinks is read, and nothing
/// is read from or written to Apple's Medications.
public enum FoodHealthKit {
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

    /// A drink entry, in standard drinks. Written only, never read.
    static let drinksType = HKQuantityType(.numberOfAlcoholicBeverages)
    static let weightType = HKQuantityType(.bodyMass)
    static let waistType = HKQuantityType(.waistCircumference)

    /// Sex, date of birth and height: what fuel's provisional estimate
    /// needs of the owner. Read only, and asked for with the rest of what
    /// the Food switch or Health sync's Body category reads, never alone.
    static let bodyFactTypes: Set<HKObjectType> = [
        HKCharacteristicType(.biologicalSex), HKCharacteristicType(.dateOfBirth), heightType,
    ]
    static let heightType = HKQuantityType(.height)

    public static let health: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil

    /// The iOS sheet for writing the dietary types and the number of
    /// alcoholic beverages, and reading the vitamin and mineral types,
    /// body weight, waist, sex, date of birth and height. Only ever called
    /// from the switch.
    static func authorize() async {
        guard let health else { return }
        let share = Set<HKSampleType>(kinds.map(\.type) + [drinksType])
        let read = Set<HKObjectType>(kinds.filter(\.micro).map(\.type) + [weightType, waistType]).union(bodyFactTypes)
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

    /// A drink entry as Health keeps it: a count of standard drinks at the
    /// moment it was logged, tagged like the entry's nutrients.
    static func drinkSample(id: String, at: Date, drinks: Double) -> HKQuantitySample {
        HKQuantitySample(
            type: drinksType, quantity: HKQuantity(unit: .count(), doubleValue: drinks), start: at, end: at, metadata: [idKey: id])
    }

    // MARK: Reading

    /// Reads what changed in Health since the last time and queues it for
    /// fuel: other apps' vitamins and minerals when the switch is on, and
    /// body weight and waist when it or Health sync's Body category is.
    @MainActor
    public static func refresh() async {
        guard let health, !FoodBridge.launchedAsDemo, !HealthSync.shared.demo, !HealthFixture.requested else { return }
        let model = FoodBridge.shared.model
        let isOn = FoodHealthLink.isOn(model.person)
        // Taken before anything is waited for: someone else may sign in.
        let body = HealthSync.shared.status.state.activeCategories.contains(.body)
        var queued = 0
        if isOn { queued += await readIntake(into: model.store, health: health) }
        // The weight history is what the trend and the expenditure figure
        // are worked from, so all of it is read, not only what Health
        // sync sends from now on.
        if isOn || body {
            queued += await readBody(.weight, into: model.store, health: health)
            queued += await readBody(.waist, into: model.store, health: health)
            queued += await model.takeBodyFacts(from: HealthBodyFacts(health: health))
        }
        if queued > 0 { model.syncSoon() }
    }

    /// The owner's sex, most recent height and year of birth, as far as
    /// Health gives them. Reading never asks for permission: what was not
    /// allowed, or is not in Health, comes back as nothing. Of the date of
    /// birth only the year is kept.
    struct HealthBodyFacts: BodyFactsSource {
        let health: HKHealthStore

        func bodyFacts() async -> BodyFacts {
            var facts = BodyFacts()
            switch (try? health.biologicalSex())?.biologicalSex {
            case .male: facts.sex = "male"
            case .female: facts.sex = "female"
            default: break
            }
            facts.birthYear = (try? health.dateOfBirthComponents())?.year
            let newest = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: FoodHealthKit.heightType)],
                sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
            if let sample = (try? await newest.result(for: health))?.first {
                facts.heightCm = sample.quantity.doubleValue(for: .meterUnit(with: .centi))
            }
            return facts
        }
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
                    // Not what either Aegis app wrote: with both on one phone,
                    // a meal logged in one is not the other's vitamins.
                    guard let sample = sample as? HKQuantitySample, sample.metadata?[idKey] == nil,
                          !HostApp.isOurs(source: sample.sourceRevision.source.bundleIdentifier, own: own)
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
    let person: RecordsPerson
    private let queue = Serial()

    init(health: HKHealthStore, person: RecordsPerson) {
        self.health = health
        self.person = person
    }

    func write(id: String, at: Date, nutrients: Nutrients, drinks: Double?) async {
        guard FoodHealthLink.isOn(person) else { return }
        let health = health
        await queue.run {
            await Self.delete(id: id, health: health)
            var samples: [HKSample] = FoodHealthKit.samples(id: id, at: at, nutrients: nutrients) {
                health.authorizationStatus(for: $0) == .sharingAuthorized
            }
            if let drinks, drinks > 0 {
                // The switch was turned on before the app wrote drinks:
                // Health has not been asked about this one type. The
                // first drink logged is when it is asked, and only then.
                if health.authorizationStatus(for: FoodHealthKit.drinksType) == .notDetermined {
                    try? await health.requestAuthorization(toShare: [FoodHealthKit.drinksType], read: [])
                }
                if health.authorizationStatus(for: FoodHealthKit.drinksType) == .sharingAuthorized {
                    samples.append(FoodHealthKit.drinkSample(id: id, at: at, drinks: drinks))
                }
            }
            guard !samples.isEmpty else { return }
            try? await health.save(samples)
        }
    }

    func remove(id: String) async {
        guard FoodHealthLink.isOn(person) else { return }
        let health = health
        await queue.run { await Self.delete(id: id, health: health) }
    }

    /// Takes out every sample this app wrote under the id, whichever
    /// nutrients it had then.
    private static func delete(id: String, health: HKHealthStore) async {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: FoodHealthKit.idKey, allowedValues: [id])
        await withTaskGroup(of: Void.self) { group in
            let types = FoodHealthKit.kinds.map(\.type) + [FoodHealthKit.drinksType]
            for type in types where health.authorizationStatus(for: type) == .sharingAuthorized {
                group.addTask { _ = try? await health.deleteObjects(of: type, predicate: predicate) }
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
