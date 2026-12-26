import AegisCore
import SwiftUI

/// What `ListNodeView` is given on a home tile whose gateway takes row
/// actions. Each closure takes the list node's id.
public struct SceneListLive {
    /// How each row is to be shown, by row id.
    var states: (String) -> [String: ListItemState]
    /// The action that can still be undone.
    var undoable: (String) -> ListOutbox.Sent?
    /// Something to tell the user about the last action.
    var notice: (String) -> String?
    /// Runs an action on a row, with the place of the option picked when
    /// the action has any, the line typed when it asks for one and the
    /// values of its form when it has one.
    var run: (String, ListItem, ListAction, Int?, String?, [String: String]?) -> Void
    /// Sends a press of a button under a board's compose field, with the
    /// text for an action that takes it; false when it was not sent.
    var board: (String, FlapComposeSpec.Action, String?, FlapAlign, [String: String]?) -> Bool = { _, _, _, _, _ in false }
    /// The button under a board's compose field that is on its way.
    var boardSending: (String) -> String? = { _ in nil }
    /// Sends a line typed into the list's compose line; false when it was
    /// not sent.
    var compose: (String, String) -> Bool = { _, _ in false }
    /// The compose line on its way, if one is.
    var composing: (String) -> String? = { _ in nil }
    /// Takes back the action with this op id.
    var undo: (String) -> Void
    /// Opens the sheet of a row that has one. Nil where the gateway opens
    /// none: such a row shows its details, as any row does.
    var openSheet: ((String, ListItem) -> Void)?
    /// Opens the sheet of a button that has one (`surface.rich.v1`): its
    /// `action_id`, and what to call the sheet until it says. Nil where
    /// the gateway opens none: the button is drawn disabled.
    var openButtonSheet: ((String, String) -> Void)?
    /// Asks the assistant to get the action's chain approved again. Nil
    /// where nothing can be asked.
    var askApproval: ((String, ListItem, ListAction) -> Void)?

    public init(
        states: @escaping (String) -> [String: ListItemState],
        undoable: @escaping (String) -> ListOutbox.Sent?, notice: @escaping (String) -> String?,
        run: @escaping (String, ListItem, ListAction, Int?, String?, [String: String]?) -> Void,
        board: @escaping (String, FlapComposeSpec.Action, String?, FlapAlign, [String: String]?) -> Bool = { _, _, _, _, _ in false },
        boardSending: @escaping (String) -> String? = { _ in nil },
        compose: @escaping (String, String) -> Bool = { _, _ in false },
        composing: @escaping (String) -> String? = { _ in nil }, undo: @escaping (String) -> Void,
        openSheet: ((String, ListItem) -> Void)? = nil,
        openButtonSheet: ((String, String) -> Void)? = nil,
        askApproval: ((String, ListItem, ListAction) -> Void)? = nil
    ) {
        self.states = states
        self.undoable = undoable
        self.notice = notice
        self.run = run
        self.board = board
        self.boardSending = boardSending
        self.compose = compose
        self.composing = composing
        self.undo = undo
        self.openSheet = openSheet
        self.openButtonSheet = openButtonSheet
        self.askApproval = askApproval
    }
}

private struct SceneListLiveKey: EnvironmentKey {
    static let defaultValue: SceneListLive? = nil
}

extension EnvironmentValues {
    /// Set on the owner's home tiles when the gateway takes row actions.
    public var sceneListLive: SceneListLive? {
        get { self[SceneListLiveKey.self] }
        set { self[SceneListLiveKey.self] = newValue }
    }
}
