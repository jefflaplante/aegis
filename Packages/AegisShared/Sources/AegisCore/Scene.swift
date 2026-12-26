import Foundation

/// Semantic color requested by a node. The client maps it to its palette;
/// the agent never chooses raw colors.
public enum Tone: String, Sendable, CaseIterable {
    case neutral, accent, ok, warn, crit, info, muted
}

/// A read-only view over one scene-graph node.
public struct SceneNode: Identifiable, Equatable, Sendable {
    public let raw: [String: JSONValue]
    /// Stable identity for diffing: the node's own id when it has one,
    /// otherwise its position in the tree.
    public let id: String

    public init(raw: [String: JSONValue], path: String = "root") {
        self.raw = raw
        self.id = raw["id"]?.stringValue ?? path
    }

    public init?(_ value: JSONValue?, path: String = "root") {
        guard let object = value?.objectValue else { return nil }
        self.init(raw: object, path: path)
    }

    public var type: String { raw["type"]?.stringValue ?? "" }
    public var nodeID: String? { raw["id"]?.stringValue }
    public var tone: Tone? { raw["tone"]?.stringValue.flatMap(Tone.init(rawValue:)) }

    public func string(_ key: String) -> String? { raw[key]?.stringValue }
    public func number(_ key: String) -> Double? { raw[key]?.numberValue }

    /// The template slot this node asks to fill, if any.
    public var slot: String? { raw["slot"]?.stringValue }

    public func numbers(_ key: String) -> [Double] {
        raw[key]?.arrayValue?.compactMap(\.numberValue) ?? []
    }

    public func strings(_ key: String) -> [String] {
        raw[key]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    public func objects(_ key: String) -> [[String: JSONValue]] {
        raw[key]?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    public func rows(_ key: String) -> [[String]] {
        raw[key]?.arrayValue?.map { $0.arrayValue?.compactMap(\.stringValue) ?? [] } ?? []
    }

    public var children: [SceneNode] {
        guard let kids = raw["children"]?.arrayValue else { return [] }
        return kids.enumerated().compactMap { index, value in
            SceneNode(value, path: "\(id)/\(index)")
        }
    }
}

extension SceneNode {
    /// Whether this node or anything nested in it (children, template
    /// fills, any property) is a node of `type`. Searches the raw JSON, so
    /// containers this build does not know are covered too.
    public func contains(type wanted: String) -> Bool {
        SceneTree.contains(type: wanted, in: .object(raw))
    }
}

public enum SceneTree {
    /// Whether `value`, or any object nested in it, has `"type": wanted`.
    public static func contains(type wanted: String, in value: JSONValue) -> Bool {
        switch value {
        case .object(let object):
            if object["type"]?.stringValue == wanted { return true }
            return object.values.contains { SceneTree.contains(type: wanted, in: $0) }
        case .array(let items):
            return items.contains { SceneTree.contains(type: wanted, in: $0) }
        default:
            return false
        }
    }

    /// Returns `root` with the node carrying `nodeID` replaced, or nil when
    /// no such node exists. A replacement without an id inherits `nodeID`
    /// so it stays addressable (mirrors the gateway).
    public static func replacing(nodeID: String, in root: JSONValue, with replacement: JSONValue) -> JSONValue? {
        guard case .object(var object) = root else { return nil }
        if object["id"]?.stringValue == nodeID {
            guard case .object(var next) = replacement else { return nil }
            if next["id"] == nil { next["id"] = .string(nodeID) }
            return .object(next)
        }
        guard case .array(var kids)? = object["children"] else { return nil }
        for index in kids.indices {
            if let updated = replacing(nodeID: nodeID, in: kids[index], with: replacement) {
                kids[index] = updated
                object["children"] = .array(kids)
                return .object(object)
            }
        }
        return nil
    }
}
