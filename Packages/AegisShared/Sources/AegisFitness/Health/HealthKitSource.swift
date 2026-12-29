#if os(iOS) && canImport(HealthKit)
import AegisCore
import Foundation
import HealthKit

/// How each type in the catalog is read from HealthKit. Read only: Health
/// sync never asks to write (the food log does, see FoodHealthKit).
enum HealthKitTypes {
    struct Quantity {
        var identifier: HKQuantityTypeIdentifier
        var unit: HKUnit
        /// Fractions are sent as percent, 0 to 100.
        var scale: Double = 1
    }

    static let perMinute = HKUnit.count().unitDivided(by: .minute())

    static func quantity(_ name: String) -> Quantity? {
        switch name {
        case "steps": return Quantity(identifier: .stepCount, unit: .count())
        case "distance_walk_run": return Quantity(identifier: .distanceWalkingRunning, unit: .meter())
        case "flights": return Quantity(identifier: .flightsClimbed, unit: .count())
        case "active_energy": return Quantity(identifier: .activeEnergyBurned, unit: .kilocalorie())
        case "exercise_min": return Quantity(identifier: .appleExerciseTime, unit: .minute())
        case "heart_rate": return Quantity(identifier: .heartRate, unit: perMinute)
        case "resting_hr": return Quantity(identifier: .restingHeartRate, unit: perMinute)
        case "walking_hr": return Quantity(identifier: .walkingHeartRateAverage, unit: perMinute)
        case "hrv_sdnn": return Quantity(identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli))
        case "vo2max": return Quantity(identifier: .vo2Max, unit: HKUnit(from: "ml/kg*min"))
        case "weight": return Quantity(identifier: .bodyMass, unit: .gramUnit(with: .kilo))
        case "body_fat": return Quantity(identifier: .bodyFatPercentage, unit: .percent(), scale: 100)
        case "spo2": return Quantity(identifier: .oxygenSaturation, unit: .percent(), scale: 100)
        case "resp_rate": return Quantity(identifier: .respiratoryRate, unit: perMinute)
        case "wrist_temp": return Quantity(identifier: .appleSleepingWristTemperature, unit: .degreeCelsius())
        case "bp_systolic": return Quantity(identifier: .bloodPressureSystolic, unit: .millimeterOfMercury())
        case "bp_diastolic": return Quantity(identifier: .bloodPressureDiastolic, unit: .millimeterOfMercury())
        default: return nil
        }
    }

    /// The HealthKit type whose samples carry a catalog type.
    static func sampleType(_ type: HealthType) -> HKSampleType? {
        switch type.name {
        case "sleep": return HKCategoryType(.sleepAnalysis)
        case "stand_hours": return HKCategoryType(.appleStandHour)
        case "workouts": return HKObjectType.workoutType()
        default: return quantity(type.name).map { HKQuantityType($0.identifier) }
        }
    }

    /// What reading a category asks permission for.
    static func readTypes(_ category: HealthCategory) -> Set<HKObjectType> {
        var types = Set<HKObjectType>(HealthCatalog.types(in: category).compactMap { sampleType($0) })
        if category == .activity { types.insert(HKObjectType.activitySummaryType()) }
        // The waist goes to the food log's goals, not to the Health page.
        // and so do sex, date of birth and height, for its estimate.
        if category == .body {
            types.insert(FoodHealthKit.waistType)
            types.formUnion(FoodHealthKit.bodyFactTypes)
        }
        return types
    }

    static func stage(_ value: Int) -> String? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: return "in_bed"
        case .awake: return "awake"
        case .asleepCore: return "core"
        case .asleepDeep: return "deep"
        case .asleepREM: return "rem"
        case .asleepUnspecified: return "asleep"
        default: return nil
        }
    }

    /// Watch, phone or other: never the device's name.
    static func source(_ sample: HKSample) -> String {
        let product = sample.sourceRevision.productType ?? ""
        if product.hasPrefix("Watch") { return "watch" }
        if product.hasPrefix("iPhone") { return "phone" }
        return "other"
    }

    static func activity(_ workout: HKWorkout) -> String {
        let indoor = (workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool) ?? false
        switch workout.workoutActivityType {
        case .running: return indoor ? "indoor_run" : "outdoor_run"
        case .walking: return indoor ? "indoor_walk" : "outdoor_walk"
        case .cycling: return indoor ? "indoor_cycle" : "outdoor_cycle"
        case .hiking: return "hike"
        case .swimming: return "swim"
        case .yoga: return "yoga"
        case .pilates: return "pilates"
        case .functionalStrengthTraining, .traditionalStrengthTraining: return "strength"
        case .coreTraining: return "core"
        case .highIntensityIntervalTraining: return "hiit"
        case .elliptical: return "elliptical"
        case .rowing: return "row"
        case .stairClimbing, .stairs: return "stairs"
        case .cardioDance, .socialDance: return "dance"
        case .mindAndBody: return "mind_and_body"
        case .cooldown: return "cooldown"
        case .flexibility: return "flexibility"
        case .mixedCardio: return "cardio"
        case .golf: return "golf"
        case .tennis: return "tennis"
        case .soccer: return "soccer"
        case .basketball: return "basketball"
        case .climbing: return "climb"
        case .downhillSkiing, .crossCountrySkiing: return "ski"
        case .snowboarding: return "snowboard"
        case .paddleSports: return "paddle"
        default: return "other"
        }
    }

    static let distances: [HKQuantityTypeIdentifier] = [
        .distanceWalkingRunning, .distanceCycling, .distanceSwimming,
        .distanceDownhillSnowSports, .distanceWheelchair,
    ]
}

/// The health store on this iPhone.
struct HealthKitSource: HealthSource {
    let store: HKHealthStore
    /// Who it is read for.
    var person: RecordsPerson = .original
    var calendar: Calendar = .current

    private static func mapped(_ error: Error) -> HealthSourceError {
        if (error as? HKError)?.code == .errorDatabaseInaccessible { return .locked }
        return .failed(error.localizedDescription)
    }

    // MARK: Changes since an anchor

    func changes(of type: HealthType, since anchor: Data?, from start: Date) async throws -> HealthChanges {
        guard let sampleType = HealthKitTypes.sampleType(type) else { return HealthChanges() }
        let known = anchor.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: sampleType, predicate: predicate, anchor: known, limit: HKObjectQueryNoLimit
            ) { _, samples, deleted, next, error in
                if let error {
                    continuation.resume(throwing: Self.mapped(error))
                    return
                }
                let samples = samples ?? []
                var changes = HealthChanges(added: samples.count)
                changes.anchor = next.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) } ?? anchor
                if let first = samples.map(\.startDate).min(), let last = samples.map(\.endDate).max() {
                    changes.span = first...Swift.max(first, last)
                }
                changes.deleted = (deleted ?? []).map(\.uuid.uuidString)
                switch type.shape {
                case .sleep:
                    changes.readings = samples.compactMap { sample in
                        guard let sample = sample as? HKCategorySample, let stage = HealthKitTypes.stage(sample.value) else { return nil }
                        return HealthReading(
                            uuid: sample.uuid.uuidString, start: sample.startDate, end: sample.endDate,
                            stage: stage, source: HealthKitTypes.source(sample))
                    }
                case .sample:
                    guard let quantity = HealthKitTypes.quantity(type.name) else { break }
                    changes.readings = samples.compactMap { sample in
                        guard let sample = sample as? HKQuantitySample else { return nil }
                        return HealthReading(
                            uuid: sample.uuid.uuidString, start: sample.startDate, end: sample.endDate,
                            value: sample.quantity.doubleValue(for: quantity.unit) * quantity.scale,
                            source: HealthKitTypes.source(sample))
                    }
                    // The food log's goals follow the same weighings.
                    if type.name == "weight" { FoodBridge.took(weights: changes.readings, deleted: changes.deleted, person: person) }
                case .workout:
                    changes.workouts = samples.compactMap { ($0 as? HKWorkout).map(Self.workout) }
                case .sum, .stat, .dailyAverage:
                    // Sent as hourly and daily figures: the span is enough.
                    break
                }
                continuation.resume(returning: changes)
            }
            store.execute(query)
        }
    }

    private static func workout(_ workout: HKWorkout) -> HealthWorkoutReading {
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?
            .doubleValue(for: .kilocalorie())
        var distance: Double?
        for identifier in HealthKitTypes.distances {
            if let sum = workout.statistics(for: HKQuantityType(identifier))?.sumQuantity() {
                distance = sum.doubleValue(for: .meter())
                break
            }
        }
        let pulse = workout.statistics(for: HKQuantityType(.heartRate))
        return HealthWorkoutReading(
            uuid: workout.uuid.uuidString, activity: HealthKitTypes.activity(workout),
            start: workout.startDate, end: workout.endDate, duration: workout.duration,
            energyKcal: energy, distanceM: distance,
            avgHR: pulse?.averageQuantity()?.doubleValue(for: HealthKitTypes.perMinute),
            maxHR: pulse?.maximumQuantity()?.doubleValue(for: HealthKitTypes.perMinute))
    }

    // MARK: Hourly and daily figures

    func buckets(of type: HealthType, from start: Date, to end: Date, hourly: Bool) async throws -> [HealthBucket] {
        if type.name == "stand_hours" { return try await standHours(from: start, to: end, hourly: hourly) }
        guard let quantity = HealthKitTypes.quantity(type.name) else { return [] }
        let quantityType = HKQuantityType(quantity.identifier)
        // The store, not the catalog, says how a type may be totalled: an
        // option it does not allow raises an exception.
        let cumulative = quantityType.aggregationStyle == .cumulative
        let options: HKStatisticsOptions = cumulative ? [.cumulativeSum] : [.discreteAverage, .discreteMin, .discreteMax, .mostRecent]
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let interval = hourly ? DateComponents(hour: 1) : DateComponents(day: 1)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: quantityType, quantitySamplePredicate: predicate, options: options,
                anchorDate: start, intervalComponents: interval)
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: Self.mapped(error))
                    return
                }
                var buckets: [HealthBucket] = []
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    guard statistics.startDate < end else { return }
                    var bucket = HealthBucket(start: statistics.startDate)
                    if cumulative {
                        guard let sum = statistics.sumQuantity() else { return }
                        bucket.sum = sum.doubleValue(for: quantity.unit) * quantity.scale
                    } else {
                        guard let mean = statistics.averageQuantity() else { return }
                        bucket.avg = mean.doubleValue(for: quantity.unit) * quantity.scale
                        bucket.min = statistics.minimumQuantity().map { $0.doubleValue(for: quantity.unit) * quantity.scale }
                        bucket.max = statistics.maximumQuantity().map { $0.doubleValue(for: quantity.unit) * quantity.scale }
                        bucket.latest = statistics.mostRecentQuantityDateInterval()?.end
                    }
                    buckets.append(bucket)
                }
                continuation.resume(returning: buckets)
            }
            store.execute(query)
        }
    }

    /// Stand hours are a category (stood or idle for each hour), not a
    /// quantity: the hours stood are counted.
    private func standHours(from start: Date, to end: Date, hourly: Bool) async throws -> [HealthBucket] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            HKQuery.predicateForCategorySamples(with: .equalTo, value: HKCategoryValueAppleStandHour.stood.rawValue),
        ])
        let calendar = self.calendar
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.appleStandHour), predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: Self.mapped(error))
                    return
                }
                // One hour counts once, whichever devices recorded it.
                var stood = Set<Date>()
                for sample in samples ?? [] {
                    let parts = calendar.dateComponents([.year, .month, .day, .hour], from: sample.startDate)
                    if let hour = calendar.date(from: parts) { stood.insert(hour) }
                }
                var counts: [Date: Double] = [:]
                for hour in stood {
                    counts[hourly ? hour : calendar.startOfDay(for: hour), default: 0] += 1
                }
                continuation.resume(returning: counts.keys.sorted().map { HealthBucket(start: $0, sum: counts[$0]) })
            }
            store.execute(query)
        }
    }

    // MARK: Rings

    func rings(from start: Date, to end: Date) async throws -> [HealthBatch.Rings] {
        var first = calendar.dateComponents([.year, .month, .day, .era], from: start)
        var last = calendar.dateComponents([.year, .month, .day, .era], from: end)
        first.calendar = calendar
        last.calendar = calendar
        let predicate = HKQuery.predicate(forActivitySummariesBetweenStart: first, end: last)
        let calendar = self.calendar
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKActivitySummaryQuery(predicate: predicate) { _, summaries, error in
                if let error {
                    continuation.resume(throwing: Self.mapped(error))
                    return
                }
                let rings = (summaries ?? []).compactMap { summary -> HealthBatch.Rings? in
                    let parts = summary.dateComponents(for: calendar)
                    guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
                    // Someone who closes the Move ring in minutes has no
                    // energy goal: the minutes are the ring.
                    let minutes = summary.activityMoveMode == .appleMoveTime
                    let move = minutes
                        ? summary.appleMoveTime.doubleValue(for: .minute())
                        : summary.activeEnergyBurned.doubleValue(for: .kilocalorie())
                    let moveGoal = minutes
                        ? summary.appleMoveTimeGoal.doubleValue(for: .minute())
                        : summary.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie())
                    return HealthBatch.Rings(
                        day: String(format: "%04d-%02d-%02d", year, month, day),
                        move: move, moveGoal: moveGoal,
                        exercise: summary.appleExerciseTime.doubleValue(for: .minute()),
                        exerciseGoal: summary.exerciseTimeGoal?.doubleValue(for: .minute()) ?? 30,
                        stand: summary.appleStandHours.doubleValue(for: .count()),
                        standGoal: summary.standHoursGoal?.doubleValue(for: .count()) ?? 12)
                }
                continuation.resume(returning: rings)
            }
            store.execute(query)
        }
    }

    func earliest() async -> Date? {
        store.earliestPermittedSampleDate()
    }
}
#endif
