import Foundation

// A form an action of a plugin's tile asks for before it runs (conduit
// surface/action_form.go): a few fields, shown in a sheet. What the user
// chose goes to the gateway as `form`, an object of field name to string,
// with the tap: in `surface_event` for a button, `surface_item_action` for
// a row's action, `surface_board_action` for a button under a board's
// compose field. The gateway checks every value again.

extension Capability {
    /// This client draws a form's text field of several lines
    /// (`multiline`) and one for e-mail addresses (`content: "email"`), and
    /// puts the form's `submit` on its button. A client that does not say
    /// so is sent the field as one line, and no `submit`.
    public static let surfaceFormsV1 = "surface.forms.v1"
}

public struct ActionForm: Equatable, Sendable {
    public static let maxFields = 6
    public static let maxOptions = 8
    /// The longest text of a field of several lines, in Unicode scalars,
    /// as the gateway counts it.
    public static let maxLongText = 10_000
    /// The longest `submit` the gateway sends.
    static let maxSubmit = 24

    public enum Kind: String, Sendable {
        /// A time of day, sent as 24-hour HH:MM.
        case time
        /// One of the field's options, sent as its value.
        case choice
        /// A line of text, or several when the field is `long`.
        case text
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public var value: String
        public var label: String
        public var id: String { value }

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    public struct Field: Equatable, Sendable, Identifiable {
        public var name: String
        public var label: String
        public var kind: Kind
        public var options: [Option]
        public var initial: String?
        public var placeholder: String?
        /// A text field that may be left empty.
        public var optional: Bool
        /// A text field of several lines: its line breaks are kept.
        public var long: Bool
        /// A text field for e-mail addresses, separated by commas.
        public var email: Bool
        public var id: String { name }

        public init(
            name: String, label: String, kind: Kind, options: [Option] = [], initial: String? = nil,
            placeholder: String? = nil, optional: Bool = false, long: Bool = false, email: Bool = false
        ) {
            self.name = name
            self.label = label
            self.kind = kind
            self.options = options
            self.initial = initial
            self.placeholder = placeholder
            self.optional = optional
            self.long = long
            self.email = email
        }

        /// The value as the gateway takes it, or nil when it would refuse it.
        public func clean(_ value: String) -> String? {
            switch kind {
            case .time:
                return ActionForm.minutes(value) == nil ? nil : value
            case .choice:
                return options.contains { $0.value == value } ? value : nil
            case .text:
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return optional ? "" : nil }
                return long ? ActionForm.cleanLong(value) : ListInput.clean(value)
            }
        }

        /// What the field holds when the sheet opens.
        public var start: String {
            if let initial, clean(initial) != nil { return initial }
            switch kind {
            case .time: return "12:00"
            case .choice: return options.first?.value ?? ""
            case .text: return ""
            }
        }
    }

    public var title: String?
    public var fields: [Field]
    /// What the button that sends the form says, when the form says.
    public var submit: String?

    /// Whether something longer than a line is written in it.
    public var isLong: Bool { fields.contains(where: \.long) }

    public init(title: String? = nil, fields: [Field], submit: String? = nil) {
        self.title = title
        self.fields = fields
        self.submit = submit
    }

    /// Nil when there is no form, or none of its fields can be shown. A
    /// field this build does not know drops the whole form's action: the
    /// gateway would refuse a tap without its value.
    public init?(_ raw: JSONValue?) {
        guard let object = raw?.objectValue, let list = object["fields"]?.arrayValue, !list.isEmpty,
              list.count <= Self.maxFields else { return nil }
        var fields: [Field] = []
        for entry in list {
            guard let field = entry.objectValue, let name = field["name"]?.stringValue, !name.isEmpty,
                  let kind = field["kind"]?.stringValue.flatMap(Kind.init(rawValue:)),
                  !fields.contains(where: { $0.name == name }) else { return nil }
            let options = (field["options"]?.arrayValue ?? []).prefix(Self.maxOptions).compactMap { option -> Option? in
                guard let value = option.objectValue?["value"]?.stringValue, !value.isEmpty else { return nil }
                let label = option.objectValue?["label"]?.stringValue ?? ""
                return Option(value: value, label: label.isEmpty ? value : label)
            }
            if kind == .choice, options.isEmpty { return nil }
            var optional = false
            if case .bool(let flag)? = field["optional"] { optional = flag }
            var long = false
            if kind == .text, case .bool(let flag)? = field["multiline"] { long = flag }
            let email = kind == .text && !long && field["content"]?.stringValue == "email"
            let label = field["label"]?.stringValue ?? ""
            let placeholder = field["placeholder"]?.stringValue
            fields.append(Field(
                name: name, label: label.isEmpty ? name : label, kind: kind, options: options,
                initial: field["default"]?.stringValue, placeholder: placeholder?.isEmpty == false ? placeholder : nil,
                optional: optional, long: long, email: email))
        }
        let title = object["title"]?.stringValue
        self.title = title?.isEmpty == false ? title : nil
        let submit = object["submit"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.submit = submit.isEmpty ? nil : String(submit.prefix(Self.maxSubmit))
        self.fields = fields
    }

    /// What every field holds when the sheet opens.
    public var start: [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.start) })
    }

    /// The values as the gateway takes them, or nil while one is missing
    /// or wrong: the sheet's button is off until this is not nil.
    public func clean(_ values: [String: String]) -> [String: String]? {
        var out: [String: String] = [:]
        for field in fields {
            guard let value = field.clean(values[field.name] ?? "") else { return nil }
            out[field.name] = value
        }
        return out
    }

    /// A text of several lines as the gateway will read it: line breaks
    /// and tabs stay, control and invisible format characters go, the ends
    /// are trimmed. Nil when nothing is left or it is too long.
    public static func cleanLong(_ text: String) -> String? {
        var scalars = String.UnicodeScalarView()
        var afterReturn = false
        for scalar in text.unicodeScalars {
            defer { afterReturn = scalar == "\r" }
            switch scalar {
            case "\n":
                if !afterReturn { scalars.append("\n") }
            case "\r", "\u{2028}", "\u{2029}":
                scalars.append("\n")
            case "\t", "\u{200D}":
                scalars.append(scalar)
            case "\u{FFFD}":
                continue
            default:
                let category = scalar.properties.generalCategory
                if category == .control || category == .format { continue }
                scalars.append(scalar)
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.unicodeScalars.count <= maxLongText else { return nil }
        return cleaned
    }

    /// The minutes since midnight of a 24-hour HH:MM, or nil.
    public static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              parts.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), hour < 24, minute < 60 else { return nil }
        return hour * 60 + minute
    }

    /// Minutes since midnight as 24-hour HH:MM.
    public static func time(minutes: Int) -> String {
        let clamped = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}
