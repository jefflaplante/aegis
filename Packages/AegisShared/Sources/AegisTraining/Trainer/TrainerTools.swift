import Foundation

/// Whether this device shows Clients and Programs: for someone who trains
/// other people. Off until it is turned on in Settings, and kept on the
/// device. Off hides them everywhere and deletes nothing.
public enum TrainerTools {
    public static let key = "aegis.trainer.tools"

    public static func isOn(in defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    public static func set(_ on: Bool, in defaults: UserDefaults = .standard) { defaults.set(on, forKey: key) }
}

/// The three parts of Training while the trainer tools are on.
public enum TrainerPart: String, CaseIterable, Sendable {
    /// The owner's own training: all there is while they are off.
    case mine
    case clients
    case programs

    var title: String { rawValue.capitalized }
}
