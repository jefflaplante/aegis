import Foundation

/// A blood test the vitals plugin knows, by its id there, with the units it
/// can compare (the first is the one it draws in).
public struct LabTest: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let units: [String]

    init(_ id: String, _ label: String, _ units: [String]) {
        self.id = id
        self.label = label
        self.units = units
    }

    /// As in vitals' `internal/lab/lab.go`. A test not here is typed by its
    /// name: vitals knows more names than these, and keeps any other as it
    /// was printed.
    public static let all: [LabTest] = [
        LabTest("vitamin_d", "Vitamin D", ["ng/mL", "nmol/L", "µg/L"]),
        LabTest("vitamin_b12", "Vitamin B12", ["pg/mL", "pmol/L", "ng/L"]),
        LabTest("folate", "Folate", ["ng/mL", "nmol/L", "µg/L"]),
        LabTest("ferritin", "Ferritin", ["ng/mL", "µg/L"]),
        LabTest("iron", "Iron", ["µg/dL", "µmol/L"]),
        LabTest("tibc", "Iron-binding capacity", ["µg/dL", "µmol/L"]),
        LabTest("transferrin_saturation", "Transferrin saturation", ["%"]),
        LabTest("hemoglobin", "Hemoglobin", ["g/dL", "g/L"]),
        LabTest("hematocrit", "Hematocrit", ["%", "L/L"]),
        LabTest("rbc", "Red blood cells", ["10^6/µL"]),
        LabTest("wbc", "White blood cells", ["10^3/µL"]),
        LabTest("platelets", "Platelets", ["10^3/µL"]),
        LabTest("mcv", "Red cell volume (MCV)", ["fL"]),
        LabTest("glucose_fasting", "Glucose, fasting", ["mg/dL", "mmol/L"]),
        LabTest("glucose", "Glucose", ["mg/dL", "mmol/L"]),
        LabTest("hba1c", "Hemoglobin A1c", ["%", "mmol/mol"]),
        LabTest("insulin", "Insulin", ["µIU/mL", "mIU/L", "pmol/L"]),
        LabTest("cholesterol", "Cholesterol, total", ["mg/dL", "mmol/L"]),
        LabTest("ldl", "LDL cholesterol", ["mg/dL", "mmol/L"]),
        LabTest("hdl", "HDL cholesterol", ["mg/dL", "mmol/L"]),
        LabTest("triglycerides", "Triglycerides", ["mg/dL", "mmol/L"]),
        LabTest("non_hdl", "Non-HDL cholesterol", ["mg/dL", "mmol/L"]),
        LabTest("apob", "Apolipoprotein B", ["mg/dL", "g/L"]),
        LabTest("lpa_mass", "Lipoprotein(a), mass", ["mg/dL", "mg/L"]),
        LabTest("lpa_molar", "Lipoprotein(a), molar", ["nmol/L"]),
        LabTest("hs_crp", "C-reactive protein (hs)", ["mg/L"]),
        LabTest("creatinine", "Creatinine", ["mg/dL", "µmol/L"]),
        LabTest("egfr", "Kidney filtration (eGFR)", ["mL/min/1.73m²"]),
        LabTest("bun", "Urea nitrogen", ["mg/dL", "mmol/L"]),
        LabTest("uric_acid", "Uric acid", ["mg/dL", "µmol/L"]),
        LabTest("alt", "ALT", ["U/L", "IU/L", "µkat/L"]),
        LabTest("ast", "AST", ["U/L", "IU/L", "µkat/L"]),
        LabTest("alp", "Alkaline phosphatase", ["U/L", "IU/L", "µkat/L"]),
        LabTest("ggt", "GGT", ["U/L", "IU/L", "µkat/L"]),
        LabTest("bilirubin", "Bilirubin, total", ["mg/dL", "µmol/L"]),
        LabTest("albumin", "Albumin", ["g/dL", "g/L"]),
        LabTest("total_protein", "Protein, total", ["g/dL", "g/L"]),
        LabTest("sodium", "Sodium", ["mmol/L", "mEq/L"]),
        LabTest("potassium", "Potassium", ["mmol/L", "mEq/L"]),
        LabTest("chloride", "Chloride", ["mmol/L", "mEq/L"]),
        LabTest("co2", "Bicarbonate (CO2)", ["mmol/L", "mEq/L"]),
        LabTest("calcium", "Calcium", ["mg/dL", "mmol/L"]),
        LabTest("magnesium", "Magnesium", ["mg/dL", "mmol/L"]),
        LabTest("phosphate", "Phosphate", ["mg/dL", "mmol/L"]),
        LabTest("zinc", "Zinc", ["µg/dL", "µmol/L"]),
        LabTest("tsh", "TSH", ["µIU/mL", "mIU/L"]),
        LabTest("free_t4", "Free T4", ["ng/dL", "pmol/L"]),
        LabTest("free_t3", "Free T3", ["pg/mL", "pmol/L"]),
        LabTest("testosterone", "Testosterone, total", ["ng/dL", "nmol/L"]),
        LabTest("homocysteine", "Homocysteine", ["µmol/L", "mg/L"]),
        LabTest("omega3_index", "Omega-3 index", ["%"]),
        LabTest("mma", "Methylmalonic acid", ["nmol/L"]),
    ]

    /// Tests whose name or unit-free words hold every word typed.
    public static func matching(_ text: String) -> [LabTest] {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !words.isEmpty else { return [] }
        return all.filter { test in
            let name = (test.label + " " + test.id.replacingOccurrences(of: "_", with: " ")).lowercased()
            return words.allSatisfy { name.contains($0) }
        }
    }
}

/// One result being typed off a lab report.
public struct LabLine: Equatable, Identifiable, Sendable {
    /// The record's id at vitals: a post sent again adds nothing.
    public let id: String
    public var test: LabTest?
    public var name = ""
    /// As printed: "31", "<0.3", "Negative".
    public var value = ""
    public var unit = ""
    /// The reference range as printed.
    public var range = ""

    public init(id: String = UUID().uuidString.lowercased()) { self.id = id }

    public var isEmpty: Bool { [name, value, range].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    public mutating func choose(_ test: LabTest) {
        self.test = test
        name = test.label
        if !test.units.contains(unit) { unit = test.units[0] }
    }

    /// The name was changed by hand: it is that test no longer.
    public mutating func rename(_ text: String) {
        name = text
        if text != test?.label { test = nil }
    }
}

/// A lab report typed in by hand, and the batch it goes to vitals as.
public struct LabEntry: Equatable, Sendable {
    public var day: Date
    public var lab = ""
    public var lines: [LabLine]

    public init(day: Date = Date(), lines: [LabLine] = [LabLine()]) {
        self.day = day
        self.lines = lines
    }

    public var filled: [LabLine] { lines.filter { !$0.isEmpty } }

    /// Why it cannot be sent, or nil.
    public func problem(now: Date = Date()) -> String? {
        if day > now { return "The day is in the future." }
        if filled.isEmpty { return "Enter at least one result." }
        for line in filled {
            let name = line.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return "Say which test \(line.value) is." }
            if line.value.trimmingCharacters(in: .whitespaces).isEmpty { return "\(name) has no value." }
        }
        return nil
    }

    private struct Record: Encodable {
        var id: String
        var day: String
        var lab: String?
        var marker: String?
        var name: String?
        var value: String
        var unit: String?
        var ref_text: String?
        var typed = true
    }

    private struct Batch: Encodable {
        var v = 1
        var batch_id: String
        var labs: [Record]
    }

    /// The body for vitals' ingest.
    public func body(batchID: String = UUID().uuidString.lowercased(), calendar: Calendar = .current) throws -> Data {
        func some(_ text: String) -> String? {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        let date = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let records = filled.map { line in
            Record(
                id: line.id, day: date, lab: some(lab), marker: line.test?.id, name: some(line.name), value: some(line.value) ?? "",
                unit: some(line.unit), ref_text: some(line.range))
        }
        return try JSONEncoder().encode(Batch(batch_id: batchID, labs: records))
    }
}
