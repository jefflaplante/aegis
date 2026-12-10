import Foundation

/// An invented household for the demo (`--demo`, "Try the demo"): a few
/// shared notes and lists, one relayed message, and for `--demo-member`
/// a member's identity and home screen with one of the owner's tiles
/// shared. Kept in AegisCore so the tests can check it reads like a
/// gateway's frames. Nothing here comes from a real household.
public enum HouseholdDemo {
    public static let member = PrincipalInfo(id: "m_robin", kind: "member", displayName: "Robin")
    public static let memberFeatures = GatewayFeatures(homeScreen: true, sharedSpace: true, relay: true)

    /// The list as the gateway sends it after the hello.
    public static func items(now: Date) -> [SharedItem] {
        let frame = (try? JSONDecoder().decode(SharedItemsIn.self, from: Data(itemsJSON.utf8))) ?? SharedItemsIn(items: [])
        return frame.items.enumerated().map { entry in
            var item = entry.element
            item.updatedAt = stamp(now.addingTimeInterval(-Double(entry.offset + 1) * 2_700))
            return item
        }
    }

    /// An item whole, as `shared_item` carries it.
    public static func item(_ id: String) -> SharedItem? {
        guard var item = items(now: Date()).first(where: { $0.id == id }) else { return nil }
        if id == "sh_demo_groceries" {
            item.entries = [
                SharedItem(id: "sh_demo_e1", kind: "list_item", title: "Oat milk", checked: true, authorName: "Robin"),
                SharedItem(id: "sh_demo_e2", kind: "list_item", title: "Coffee beans", authorName: "the owner"),
                SharedItem(id: "sh_demo_e3", kind: "list_item", title: "Lemons", authorName: "Robin"),
            ]
        }
        if id == "sh_demo_packing" {
            item.entries = [
                SharedItem(id: "sh_demo_p1", kind: "list_item", title: "Rain jackets", checked: true),
                SharedItem(id: "sh_demo_p2", kind: "list_item", title: "Chargers"),
            ]
        }
        item.truncated = false
        return item
    }

    /// One message relayed to this person.
    public static let notice = RelayNoticeIn(
        from: "m_robin", fromName: "Robin", agent: "Rex",
        text: "Running late, back around 7. Could someone take the bins out?")

    /// The message a member is relayed in `--demo-member`.
    public static let ownerNotice = RelayNoticeIn(
        from: "owner", fromName: "the owner", agent: "Rex",
        text: "The plumber comes on Thursday morning; the side gate will be open.")

    /// One sender the demo member has muted.
    public static let mutes = RelayMutesIn(mutes: [RelayMutesIn.Muted(sender: "s_0a1b2c3d4e", name: "a household member")])

    /// A member's home screen: one tile of their own, one the owner shares
    /// with a device the member is not granted.
    public static func memberHome(now: Date) -> SurfaceOp {
        let widgets = (try? JSONDecoder().decode([SurfaceWidget].self, from: Data(memberHomeJSON.utf8))) ?? []
        let stamped = widgets.map { widget -> SurfaceWidget in
            var tile = widget
            tile.updatedAt = stamp(now.addingTimeInterval(-1_800))
            return tile
        }
        return SurfaceOp(scope: HomeBoard.slot, op: "snapshot", rev: 3, widgets: stamped)
    }

    private static func stamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static let itemsJSON = #"""
    {"type":"shared_items","request_id":"","items":[
      {"id":"sh_demo_groceries","kind":"list","title":"Groceries","author":"m_robin","author_name":"Robin",
       "audience":["all"],"audience_names":["everyone"],"entry_count":3,"can_change":true,"pinned":true},
      {"id":"sh_demo_wifi","kind":"note","title":"Guest network","author":"owner","author_name":"the owner",
       "audience":["all"],"audience_names":["everyone"],
       "body":"The guest network name and password are on the card by the door. Ask before plugging anything into the router.",
       "can_change":false},
      {"id":"sh_demo_packing","kind":"list","title":"Weekend packing","author":"owner","author_name":"the owner",
       "audience":["owner","m_robin"],"audience_names":["the owner","Robin"],"entry_count":2,"can_change":true},
      {"id":"sh_demo_plants","kind":"note","title":"Plants","author":"m_robin","author_name":"Robin",
       "audience":["all"],"audience_names":["everyone"],
       "body":"Water the fern on Mondays and Thursdays. The cactus needs nothing until spring.","can_change":true}
    ]}
    """#

    private static let memberHomeJSON = #"""
    [
      {"id": "todo", "slot": "home", "title": "My list", "order": 10,
       "root": {"type": "checklist", "items": [
         {"id": "post", "label": "Post the parcel"},
         {"id": "call", "label": "Call the garage", "done": true}]}},
      {"id": "shared.bins", "slot": "home", "title": "Bin day", "order": 20, "span": 2, "shared": true,
       "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
         {"type": "metric", "label": "Next collection", "value": "Monday"},
         {"type": "text", "value": "Recycling this week"},
         {"type": "text", "value": "Unavailable", "style": "caption"},
         {"type": "action", "label": "Remind me", "action_id": "remind_bins"}]}}
    ]
    """#
}
