import Foundation

// Household members (Conduit's multi-user design; docs/rich-client.md,
// "Household members" and "Member home screen and devices"). Once an
// install has members, `gateway_info` says who the connection acts for
// (`principal`) and, for a member, which owner features it may use
// (`features`). An older gateway, or an install without members, sends
// neither: that is the owner, and nothing changes.
//
// The gateway enforces every rule here. This app reads the flags only so
// it does not offer what the gateway would refuse anyway, and does not
// declare in `client_hello` what the gateway would ignore.

/// `gateway_info.principal`: who the connection acts for.
public struct PrincipalInfo: Codable, Equatable, Sendable {
    /// "owner", or "m_<name>" for a member.
    public var id: String
    /// "owner", "member" or "system".
    public var kind: String
    /// The member's name as the owner set it; may be empty.
    public var displayName: String?

    public init(id: String, kind: String, displayName: String? = nil) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
    }

    public var isMember: Bool { kind == "member" }

    /// Read leniently: without a string `kind` there is no principal.
    init?(json: JSONValue?) {
        guard case .object(let fields)? = json, case .string(let kind)? = fields["kind"], !kind.isEmpty else {
            return nil
        }
        self.kind = kind
        id = fields["id"]?.stringValue ?? ""
        let name = (fields["display_name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        displayName = name.isEmpty ? nil : name
    }
}

/// `gateway_info.features`: what a member's connection may use. Sent to
/// members only. A missing or false flag means the feature is not there.
public struct GatewayFeatures: Codable, Equatable, Sendable {
    public var homeScreen = false
    public var entities = false
    public var voice = false
    public var mediaUpload = false
    public var sharedSpace = false
    public var relay = false
    /// Pages, and saved views, of the member's own (a gateway from before
    /// they had them does not send these).
    public var homePages = false
    public var savedViews = false

    public init(
        homeScreen: Bool = false, entities: Bool = false, voice: Bool = false,
        mediaUpload: Bool = false, sharedSpace: Bool = false, relay: Bool = false,
        homePages: Bool = false, savedViews: Bool = false
    ) {
        self.homeScreen = homeScreen
        self.entities = entities
        self.voice = voice
        self.mediaUpload = mediaUpload
        self.sharedSpace = sharedSpace
        self.relay = relay
        self.homePages = homePages
        self.savedViews = savedViews
    }

    /// Only a JSON `true` turns a flag on.
    init?(json: JSONValue?) {
        guard case .object(let fields)? = json else { return nil }
        func on(_ key: String) -> Bool { fields[key] == .bool(true) }
        homeScreen = on("home_screen")
        entities = on("entities")
        voice = on("voice")
        mediaUpload = on("media_upload")
        sharedSpace = on("shared_space")
        relay = on("relay")
        homePages = on("home_pages")
        savedViews = on("saved_views")
    }
}

/// The plugins this app keeps records for, by their names on the gateway.
/// The owner may use them all; a member those `gateway_info.plugins` names.
public enum DataPlugin: String, CaseIterable, Sendable {
    /// Training.
    case training = "reps"
    /// The food log.
    case food = "fuel"
    /// Health sync and lab results.
    case health = "vitals"
}

/// What this connection may use, worked out from `gateway_info`. Every
/// owner-only affordance asks this, so one table decides (see
/// `MembersTests.testGatingTable`).
///
/// Without `principal`, or with a principal that is not a member, the
/// connection is the owner's and everything is as it was before members.
/// A member gets what its `features` turn on; a member whose features are
/// missing gets none of them. Client tools and client
/// node types are never a member's: the gateway ignores them for members,
/// so they have no flag.
public struct MemberAccess: Codable, Equatable, Sendable {
    public var principal: PrincipalInfo?
    public var features: GatewayFeatures?
    /// `gateway_info.plugins`, a member's only.
    public var plugins: [String]?
    /// What `gateway_info.supports` says of a member's own plugin tiles
    /// (`surface.list.v1`, `surface.list.v2`, `surface.sheet.v1`): the
    /// gateway lists these to a member only while they have such a tile.
    /// Nil for the owner, and from a gateway without them.
    public var tileCapabilities: [String]?

    public init(
        principal: PrincipalInfo? = nil, features: GatewayFeatures? = nil, plugins: [String]? = nil,
        supports: [String]? = nil
    ) {
        self.principal = principal
        self.features = features
        self.plugins = plugins
        if principal?.isMember == true, let supports {
            let offered = Self.tileCapabilityNames.filter(supports.contains)
            tileCapabilities = offered.isEmpty ? nil : offered
        }
    }

    private static let tileCapabilityNames = [
        Capability.surfaceListV1, Capability.surfaceListV2, Capability.surfaceSheetV1,
    ]

    public init(_ info: GatewayInfo?) {
        self.init(principal: info?.principal, features: info?.features, plugins: info?.plugins, supports: info?.supports)
    }

    /// The owner's access: everything, as before members existed.
    public static let owner = MemberAccess()

    public var isMember: Bool { principal?.isMember == true }

    private func flag(_ value: (GatewayFeatures) -> Bool) -> Bool {
        guard isMember else { return true }
        return features.map(value) ?? false
    }

    /// The home screen (`surface.home.v1`).
    public var homeScreen: Bool { flag(\.homeScreen) }
    /// Home pages: the strip, the page keys and "Move to page".
    public var homePages: Bool { flag { $0.homeScreen && $0.homePages } }
    /// Saved views: the Canvas button's list and its keys.
    public var savedViews: Bool { flag { $0.homeScreen && $0.savedViews } }
    /// Whether rows, compose lines and sheets of home tiles work: the
    /// owner's as the gateway supports them, a member's while they have a
    /// plugin of their own that draws tiles.
    public var tileActions: Bool {
        !isMember || (homeScreen && tileCapabilities?.contains(Capability.surfaceListV1) == true)
    }
    /// Home devices (`entities`).
    public var entities: Bool { flag(\.entities) }
    /// Attaching images to a message.
    public var imageAttachments: Bool { flag(\.mediaUpload) }
    /// Speech recognition and speech on the gateway.
    public var gatewayVoice: Bool { flag(\.voice) }
    /// Tools and node types this app declares in `client_hello`.
    public var clientDeclarations: Bool { !isMember }
    /// Training, the food log, or Health sync and lab results: whether the
    /// gateway takes this person's records for that plugin.
    public func uses(_ plugin: DataPlugin) -> Bool { !isMember || plugins?.contains(plugin.rawValue) == true }
    /// The household space. The owner learns whether it is there from the
    /// answer to `shared.v1`; a member from `shared_space` as well.
    public var householdSpace: Bool { flag(\.sharedSpace) }
    /// Relay notices.
    public var relay: Bool { flag(\.relay) }

    /// The capabilities to declare in `client_hello`: `owner` (everything
    /// this build declares) less what this connection may not use.
    public func capabilities(from owner: [String] = Capability.declared) -> [String] {
        guard isMember else { return owner }
        return owner.filter { capability in
            switch capability {
            case Capability.surfaceHomeV1: return homeScreen
            case Capability.surfaceHomePagesV1: return homePages
            case Capability.surfaceViewsV1: return savedViews
            // Row actions and sheets are for the tiles of the member's own
            // plugins; the gateway says when there are any.
            case Capability.surfaceListV1, Capability.surfaceListV2, Capability.surfaceSheetV1:
                return tileActions && tileCapabilities?.contains(capability) == true
            case Capability.entities: return entities
            // Declaring cameras.v1 is for the assistant's side, which is
            // the owner's. A member allowed to see cameras learns it
            // from `gateway_info.supports` (CameraSupport).
            case Capability.camerasV1: return false
            case Capability.sharedV1: return householdSpace || relay
            // A split-flap board is only drawn: a member's scenes may hold
            // one, so a member declares surface.flap.v1 like the owner. So
            // with surface.media.v1: a shared tile's slider and buttons
            // are drawn, and disabled like its other actions. So with
            // surface.layout.v1: a shared tile's size is drawn; resetting
            // a tile is the owner's, and the gateway refuses it to a member.
            // With cameras.wall.v1 a shared tile's cameras are drawn as the
            // owner sees them, where the member may see cameras at all.
            default: return true
            }
        }
    }

    /// What a `client_hello` built for this access declares. When a
    /// `gateway_info` arrives mid-connection (a member's features changed)
    /// and this differs from what the connection declared, the app
    /// reconnects so the gateway hears the new set.
    public var helloSignature: HelloSignature {
        HelloSignature(capabilities: capabilities(), clientDeclarations: clientDeclarations)
    }

    /// What has to be forgotten when the access changes from `old` to this.
    public func changes(from old: MemberAccess) -> AccessChanges {
        AccessChanges(
            clearHome: old.homeScreen && !homeScreen,
            resetSavedViews: old.savedViews && !savedViews,
            resetEntities: old.entities && !entities,
            dropAttachments: old.imageAttachments && !imageAttachments,
            hideHousehold: (old.householdSpace && !householdSpace) || (old.relay && !relay))
    }

    /// The badge that says who is signed in; nil for the owner, who needs
    /// none.
    public var signedInAs: String? {
        guard isMember else { return nil }
        if let name = principal?.displayName { return "Signed in as \(HouseholdText.line(name, limit: 40))" }
        return "Signed in as a household member"
    }
}

/// What a `client_hello` declared.
public struct HelloSignature: Equatable, Sendable {
    public var capabilities: [String]
    public var clientDeclarations: Bool

    public init(capabilities: [String], clientDeclarations: Bool) {
        self.capabilities = capabilities
        self.clientDeclarations = clientDeclarations
    }
}

/// What the app forgets when a connection's access narrows.
public struct AccessChanges: Equatable, Sendable {
    public var clearHome = false
    public var resetSavedViews = false
    public var resetEntities = false
    public var dropAttachments = false
    public var hideHousehold = false

    public init(
        clearHome: Bool = false, resetSavedViews: Bool = false, resetEntities: Bool = false,
        dropAttachments: Bool = false, hideHousehold: Bool = false
    ) {
        self.clearHome = clearHome
        self.resetSavedViews = resetSavedViews
        self.resetEntities = resetEntities
        self.dropAttachments = dropAttachments
        self.hideHousehold = hideHousehold
    }
}
