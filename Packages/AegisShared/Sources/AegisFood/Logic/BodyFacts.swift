import Foundation

/// What Apple Health says of the owner's body, for fuel's provisional
/// expenditure estimate. A field is nil when Health has no value, when the
/// owner did not allow it to be read (Health does not say which), or when
/// the value is one fuel has no use for.
public struct BodyFacts: Equatable, Sendable {
    /// "male" or "female". Health's "other" and "not set" are nil.
    public var sex: String?
    /// The most recent height, in centimetres.
    public var heightCm: Double?
    /// The year only: the date of birth never leaves Health.
    public var birthYear: Int?

    public init(sex: String? = nil, heightCm: Double? = nil, birthYear: Int? = nil) {
        self.sex = sex
        self.heightCm = heightCm
        self.birthYear = birthYear
    }

    /// The fields as fuel's settings, without what fuel would refuse: a
    /// height outside 100 to 250 cm, a birth year before 1900 or after
    /// `thisYear`. Height is kept to a tenth of a centimetre.
    func settings(thisYear: Int) -> [(key: String, value: Any, text: String)] {
        var out: [(key: String, value: Any, text: String)] = []
        if let sex, sex == "male" || sex == "female" { out.append(("sex", sex, sex)) }
        if let heightCm, (100...250).contains(heightCm) {
            let cm = (heightCm * 10).rounded() / 10
            out.append(("height_cm", cm, String(format: "%.1f", cm)))
        }
        if let birthYear, (1900...thisYear).contains(birthYear) { out.append(("birth_year", birthYear, String(birthYear))) }
        return out
    }
}

/// Where the body facts come from: Apple Health on a phone, a fake in tests.
public protocol BodyFactsSource: Sendable {
    func bodyFacts() async -> BodyFacts
}
