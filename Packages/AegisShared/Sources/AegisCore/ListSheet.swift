import Foundation

// Sheets (conduit docs/plugins.md, "Sheets"; `surface.sheet.v1`). A row of
// a plugin's home tile that carries `sheet` opens another view of that
// plugin over the home screen. The app names the row, never the view: the
// gateway reads what to draw from the tile it holds and answers with a
// widget whose id is `plugin.<plugin>.<view>.<key>`. That widget is kept
// with the home tiles while the sheet is open, so its rows act, wait, undo
// and are refused exactly as a tile's do; it is never drawn as a tile and
// never kept for the next launch.

extension Capability {
    /// This client opens sheets from rows that carry `sheet`, and draws an
    /// item's `input_text` and the `edit` icon.
    public static let surfaceSheetV1 = "surface.sheet.v1"
}

public enum PluginSheet {
    /// Whether a home widget id is a sheet's: `plugin.<plugin>.<view>`
    /// followed by a key of twelve hex digits.
    public static func isSheet(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "plugin", !parts[1].isEmpty, !parts[2].isEmpty else { return false }
        let key = parts[3]
        return key.count == 12 && key.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// Whether the gateway opens sheets for this connection.
    public static func available(supports: [String]?) -> Bool {
        supports?.contains(Capability.surfaceSheetV1) == true
    }

    /// A short sentence for a sheet that was not opened.
    public static func reason(code: String?, message: String?) -> String {
        switch code {
        case "busy": return "Too many sheets are open. Close one first"
        case "rate_limited": return "Too many at once. Try again in a moment"
        case "draining": return "The gateway is restarting. Try again in a moment"
        case "unknown_item", "no_sheet": return "That row is no longer there"
        case "forbidden": return "Not available on this connection"
        default:
            if let message, !message.isEmpty { return message }
            return "It could not be opened"
        }
    }
}

/// The user opened a row that has a `sheet`, or pressed a button that has
/// one (`surface.rich.v1`). A row is named by its list and its own id; a
/// button by its `action_id` alone, with neither of the other two.
public struct SurfaceSheetOpenOut: Encodable, Equatable, Sendable {
    public let type = "surface_sheet_open"
    public var scope = "home"
    public var widgetID: String
    public var nodeID: String?
    public var itemID: String?
    public var actionID: String?
    public var requestID: String

    enum CodingKeys: String, CodingKey {
        case type, scope
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case itemID = "item_id"
        case actionID = "action_id"
        case requestID = "request_id"
    }

    /// A row's sheet.
    public init(widgetID: String, nodeID: String, itemID: String, requestID: String) {
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.itemID = itemID
        self.requestID = requestID
    }

    /// A button's sheet.
    public init(widgetID: String, actionID: String, requestID: String) {
        self.widgetID = widgetID
        self.actionID = actionID
        self.requestID = requestID
    }

    /// The frame that asks for the sheet `origin` opens.
    public init(origin: SheetOrigin, requestID: String) {
        switch origin {
        case .row(let key):
            self.init(widgetID: key.widgetID, nodeID: key.nodeID, itemID: key.itemID, requestID: requestID)
        case .button(let widgetID, let actionID):
            self.init(widgetID: widgetID, actionID: actionID, requestID: requestID)
        }
    }
}

/// What a sheet was opened from: a row of a list, or a button.
public enum SheetOrigin: Equatable, Sendable {
    case row(ListRowKey)
    case button(widgetID: String, actionID: String)

    /// The tile, or the sheet, the row or button is on.
    public var widgetID: String {
        switch self {
        case .row(let key): return key.widgetID
        case .button(let widgetID, _): return widgetID
        }
    }
}

/// The user closed a sheet. Not answered.
public struct SurfaceSheetCloseOut: Encodable, Equatable, Sendable {
    public let type = "surface_sheet_close"
    public var sheetID: String

    enum CodingKeys: String, CodingKey {
        case type
        case sheetID = "sheet_id"
    }

    public init(sheetID: String) { self.sheetID = sheetID }
}

/// The gateway's answer to a `surface_sheet_open`.
public struct SurfaceSheetIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    public var sheetID: String?
    /// The sheet as it stands, and the rows that are not simply as it has
    /// them. Later changes arrive as home ops for `sheetID`.
    public var widget: SurfaceWidget?
    public var itemStates: [ListItemState]?
    public var code: String?
    public var message: String?

    enum CodingKeys: String, CodingKey {
        case ok, widget, code, message
        case requestID = "request_id"
        case sheetID = "sheet_id"
        case itemStates = "item_states"
    }

    public init(
        requestID: String, ok: Bool, sheetID: String? = nil, widget: SurfaceWidget? = nil,
        itemStates: [ListItemState]? = nil, code: String? = nil, message: String? = nil
    ) {
        self.requestID = requestID
        self.ok = ok
        self.sheetID = sheetID
        self.widget = widget
        self.itemStates = itemStates
        self.code = code
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        sheetID = try? c.decodeIfPresent(String.self, forKey: .sheetID)
        widget = try? c.decodeIfPresent(SurfaceWidget.self, forKey: .widget)
        itemStates = try? c.decodeIfPresent([ListItemState].self, forKey: .itemStates)
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
    }
}

/// The sheet this device has up, or is waiting for.
public struct OpenSheet: Equatable, Sendable {
    /// A sheet asked for from a row or a button of the one that is up.
    public struct Pending: Equatable, Sendable {
        public var origin: SheetOrigin
        public var requestID: String
        public var title: String

        public init(origin: SheetOrigin, requestID: String, title: String) {
            self.origin = origin
            self.requestID = requestID
            self.title = title
        }

        public init(origin: ListRowKey, requestID: String, title: String) {
            self.init(origin: .row(origin), requestID: requestID, title: title)
        }
    }

    /// The row or button that opened it: asked for again after a reconnect.
    public var origin: SheetOrigin
    public var requestID: String
    /// Shown until the sheet itself says what it is called.
    public var title: String
    /// The sheet's widget, once the gateway has answered.
    public var sheetID: String?
    /// The sheet that takes this one's place when it arrives.
    public var next: Pending?
    /// Why it could not be opened.
    public var failure: String?

    public init(origin: SheetOrigin, requestID: String, title: String, sheetID: String? = nil) {
        self.origin = origin
        self.requestID = requestID
        self.title = title
        self.sheetID = sheetID
    }

    public init(origin: ListRowKey, requestID: String, title: String, sheetID: String? = nil) {
        self.init(origin: .row(origin), requestID: requestID, title: title, sheetID: sheetID)
    }

    /// What an answer to `requestID` is for: this sheet while it has not
    /// arrived, or the one asked for from it. Nil for any other answer.
    public func waiting(for requestID: String) -> Pending? {
        if let next { return next.requestID == requestID ? next : nil }
        guard sheetID == nil, failure == nil, self.requestID == requestID else { return nil }
        return Pending(origin: origin, requestID: requestID, title: title)
    }
}
