import Foundation

/// A supplement being written: what is typed or came from its label, and
/// what saving it would change.
struct SupplementDraft: Equatable {
    static let week = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    /// The first day a change of amounts counts from.
    enum From: Hashable { case today, start, day }

    /// A figure the label leaves open, with the answers there are.
    struct Question: Equatable {
        struct Answer: Equatable {
            var label: String
            var sets: Nutrients
            var form: String
        }
        var key: String
        var text: String
        var answers: [Answer]
    }

    /// What was, and what is now.
    struct Change: Equatable, Identifiable {
        var title: String
        var was: String
        var now: String
        var id: String { title }
    }

    private(set) var original: Supplement?
    var name = ""
    var brand = ""
    var doseLabel = ""
    var servingLabel = ""
    var servingUnits = "1"
    var doseUnits = "1" { didSet { reword() } }
    /// The last number of units typed in full, which the wording speaks for.
    private var spoken: Double?
    /// Nutrient keys in the order added, and what is typed for a serving.
    var keys: [String] = []
    var amounts: [String: String] = [:]
    var forms: [String: String] = [:]
    var other: [OtherIngredient] = []
    var note = ""
    var barcode = ""
    var slots: Set<String> = ["morning"]
    var days = "all"
    var weekdays: Set<String> = []
    var from = From.today
    var fromDay = ""

    /// The label the figures were taken from, beside which they are checked.
    private(set) var label: SupplementLabel?
    private(set) var questions: [Question] = []
    var answered: [String: String] = [:]
    /// Figures under keys this app does not know. They go back as they came.
    private var unknown: Nutrients = [:]

    init(_ s: Supplement?, today: String) {
        original = s
        fromDay = today
        guard let s else { return }
        name = s.name
        brand = s.brand ?? ""
        doseLabel = s.doseLabel
        servingLabel = s.servingLabel ?? ""
        servingUnits = Self.fine(s.servingUnits)
        doseUnits = Self.fine(s.doseUnits)
        spoken = s.doseUnits
        take(s.perServing)
        forms = s.forms ?? [:]
        other = s.other ?? []
        note = s.note ?? ""
        barcode = s.barcode ?? ""
        slots = Set(s.schedule.slots)
        let stored = s.schedule.days.lowercased()
        let chosen = Set(stored.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }).intersection(Self.week)
        days = ["all", "training", "rest"].contains(stored) ? stored : chosen.isEmpty ? "all" : "weekdays"
        weekdays = chosen
    }

    private mutating func take(_ per: Nutrients) {
        keys = NutrientInfo.all.map(\.key).filter { per[$0] != nil }
        amounts = per.filter { NutrientInfo.info($0.key) != nil }.mapValues(Self.fine)
        unknown = per.filter { NutrientInfo.info($0.key) == nil }
    }

    /// Up to four decimals: a dose of EPA is 0.647 g.
    static func fine(_ v: Double) -> String {
        let r = FoodMath.round4(v)
        return r == r.rounded() && abs(r) < 1e12 ? String(Int(r)) : String(r)
    }

    // MARK: From a label

    /// Fills the draft from a label. What a serving holds is replaced
    /// whole; a name the owner gave is kept, and so is how much they take.
    mutating func apply(_ label: SupplementLabel) {
        let wholeServing = Self.units(doseUnits) == Self.units(servingUnits)
        self.label = label
        if name.isEmpty { name = String((label.name ?? "").prefix(120)) }
        if brand.isEmpty { brand = String((label.brand ?? "").prefix(120)) }
        if let code = label.barcode, !code.isEmpty { barcode = code }
        if let serving = label.servingLabel, !serving.isEmpty { servingLabel = String(serving.prefix(60)) }
        if let units = label.servingUnits, units > 0 {
            servingUnits = Self.fine(units)
            if wholeServing { doseUnits = servingUnits }
        }
        if doseLabel.isEmpty { doseLabel = servingLabel }
        take(label.perServing)
        forms = label.forms ?? [:]
        other = label.other ?? []
        answered = [:]
        questions = (label.rows ?? []).compactMap(Self.question)
    }

    /// Vitamin A and E in IU, and vitamin A that does not say how much of
    /// it is retinol. The factors are the ones fuel uses (ref/label.go).
    static func question(_ row: LabelRead) -> Question? {
        guard row.review != nil, let key = row.key else { return nil }
        let iu = row.text.range(of: #"[\d.]+ IU"#, options: [.regularExpression, .caseInsensitive])
            .flatMap { Double(row.text[$0].dropLast(3)) }
        switch key {
        case "vitamin_a":
            guard let ug = iu.map({ $0 * 0.3 }) ?? row.amount, ug > 0 else { return nil }
            return Question(
                key: key, text: row.text,
                answers: [
                    .init(label: "Retinol", sets: ["vitamin_a": ug, "retinol": ug], form: "retinol"),
                    .init(label: "Beta-carotene", sets: ["vitamin_a": ug, "retinol": 0], form: "beta-carotene"),
                ])
        case "vitamin_e":
            guard let iu else { return nil }
            return Question(
                key: key, text: row.text,
                answers: [
                    .init(label: "Natural (d-alpha)", sets: [key: iu * 0.67], form: "d-alpha-tocopherol"),
                    .init(label: "Synthetic (dl-alpha)", sets: [key: iu * 0.45], form: "dl-alpha-tocopherol"),
                ])
        default: return nil
        }
    }

    mutating func answer(_ question: Question, _ answer: Question.Answer) {
        answered[question.key] = answer.label
        forms[question.key] = answer.form
        for (key, value) in answer.sets {
            if value > 0 { set(key, Self.fine(value)) } else { remove(key) }
        }
    }

    mutating func set(_ key: String, _ text: String) {
        if !keys.contains(key) { keys.append(key) }
        amounts[key] = text
    }

    mutating func remove(_ key: String) {
        keys.removeAll { $0 == key }
        amounts[key] = nil
    }

    // MARK: To a supplement

    private static func units(_ text: String) -> Double? {
        FoodUI.parse(text).flatMap { $0 > 0 && $0 <= 1000 ? $0 : nil }
    }

    private static let words = ["capsule", "softgel", "tablet", "scoop", "drop", "lozenge", "packet", "serving"]

    /// "2 capsules" with the units changed to 1 becomes "1 capsule". Wording
    /// with another figure in it, such as "1 scoop (5 g)", or that did not
    /// begin with the old number, is the owner's to change.
    private mutating func reword() {
        guard let units = Self.units(doseUnits) else { return }
        defer { spoken = units }
        let parts = doseLabel.split(separator: " ", maxSplits: 1).map(String.init)
        guard let old = spoken, old != units, parts.count == 2, Self.units(parts[0]) == old,
              !parts[1].contains(where: \.isNumber)
        else { return }
        var rest = parts[1]
        if let word = Self.words.first(where: { rest == $0 || rest == $0 + "s" }) { rest = units <= 1 ? word : word + "s" }
        doseLabel = "\(Self.fine(units)) \(rest)"
    }

    /// Why it cannot be saved, or nil.
    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give it a name." }
        if Self.units(servingUnits) == nil || Self.units(doseUnits) == nil { return "Units are a number above 0." }
        if let key = keys.first(where: { !(amounts[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty && FoodUI.parse(amounts[$0] ?? "") == nil }) {
            return "\(NutrientInfo.info(key)?.label ?? key): \"\(amounts[key] ?? "")\" is not a number."
        }
        if slots.isEmpty { return "Choose when it is taken." }
        if days == "weekdays" && weekdays.isEmpty { return "Choose its days." }
        return nil
    }

    /// The supplement as it would be saved.
    var supplement: Supplement {
        func text(_ s: String, _ most: Int) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(most)) }
        func some(_ s: String) -> String? { s.isEmpty ? nil : s }
        let schedule = Schedule(
            slots: Slot.all.filter(slots.contains),
            days: days == "weekdays" ? Self.week.filter(weekdays.contains).joined(separator: ",") : days)
        var s = original ?? Supplement(name: "", schedule: schedule)
        s.name = text(name, 120)
        s.brand = some(text(brand, 120))
        s.doseLabel = text(doseLabel, 60)
        s.servingLabel = some(text(servingLabel, 60))
        s.servingUnits = Self.units(servingUnits) ?? 1
        s.doseUnits = Self.units(doseUnits) ?? 1
        s.perServing = unknown
        for key in keys {
            if let v = FoodUI.parse(amounts[key] ?? ""), v > 0 { s.perServing[key] = v }
        }
        s.forms = forms.filter { s.perServing[$0.key] != nil && !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        s.other = other
        s.note = some(text(note, 2000))
        s.barcode = some(text(barcode, 32))
        s.schedule = schedule
        s.confirmed = true
        s.appliesFrom = nil
        s.settle()
        if let label {
            s.source = label.source
            s.sourceRef = label.sourceRef
            s.sourceDate = label.sourceDate
        } else if original.map({ !s.sameAmounts(as: $0) }) ?? true {
            s.source = SupplementSource.typed
            s.sourceRef = nil
            s.sourceDate = nil
        }
        if changesAmounts(s) {
            switch from {
            case .today: break
            case .start: s.appliesFrom = Supplement.start
            case .day: s.appliesFrom = fromDay
            }
        }
        return s
    }

    private func changesAmounts(_ s: Supplement) -> Bool { original.map { !s.sameAmounts(as: $0) } ?? false }
    /// Whether saving makes a new revision, which starts on some day.
    var changesAmounts: Bool { changesAmounts(supplement) }

    /// What a dose is of, and what one holds, before and after.
    static func changes(_ was: Supplement, _ now: Supplement) -> [Change] {
        var out: [Change] = []
        func add(_ title: String, _ a: String?, _ b: String?) {
            let (a, b) = (a ?? "", b ?? "")
            if a != b { out.append(Change(title: title, was: a.isEmpty ? "none" : a, now: b.isEmpty ? "none" : b)) }
        }
        add("Name", was.name, now.name)
        add("Brand", was.brand, now.brand)
        add("Dose", was.doseLabel, now.doseLabel)
        add("Serving", was.servingLabel, now.servingLabel)
        add("Units in a serving", fine(was.servingUnits), fine(now.servingUnits))
        add("Units in a dose", fine(was.doseUnits), fine(now.doseUnits))
        let known = NutrientInfo.all.map(\.key)
        let rest = Set(was.perDose.keys).union(now.perDose.keys).subtracting(known).sorted()
        for key in known + rest {
            let info = NutrientInfo.info(key)
            func figure(_ s: Supplement) -> String? { s.perDose[key].map { "\(fine($0)) \(FoodUI.unit(info?.unit ?? ""))" } }
            add(info?.label ?? key, figure(was), figure(now))
        }
        for key in Set((was.forms ?? [:]).keys).union((now.forms ?? [:]).keys).sorted() {
            add("\(NutrientInfo.info(key)?.label ?? key), form", was.forms?[key], now.forms?[key])
        }
        func others(_ s: Supplement) -> String { (s.other ?? []).map(words).joined(separator: ", ") }
        add("Also in it", others(was), others(now))
        add("When", when(was.schedule), when(now.schedule))
        return out
    }

    static func words(_ o: OtherIngredient) -> String {
        [o.name, (o.amount ?? 0) > 0 ? "\(fine(o.amount ?? 0)) \(o.unit ?? "")" : ""].filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func when(_ schedule: Schedule) -> String {
        let slots = Slot.all.filter(schedule.slots.contains).map { Slot.label($0).lowercased() }.joined(separator: ", ")
        switch schedule.days.lowercased() {
        case "", "all": return "\(slots), every day"
        case "training": return "\(slots), training days"
        case "rest": return "\(slots), rest days"
        default: return "\(slots), \(schedule.days)"
        }
    }

    var changes: [Change] { original.map { Self.changes($0, supplement) } ?? [] }
}
