import AegisCore
import AegisScene
import SwiftUI

extension AppModel: SceneActionTarget {}

extension SceneAction {
    init(model: AppModel, widgetID: String?) {
        self.init(target: model, widgetID: widgetID)
    }
}

extension SceneNodeDrawing {
    /// The nodes only this app draws: home devices, readings bound to one,
    /// and cameras. Called when the app model is made.
    static func registerHome() {
        register(.entity) { EntityNodeView(node: $0) }
        register(.camera) { CameraNodeView(node: $0) }
        register(.cameraTimeline) { CameraTimelineNodeView(node: $0) }
        register(.cameraWall) { CameraWallNodeView(node: $0) }
        register(.house) { HouseNodeView(node: $0) }
        register(.sourced) { SourcedNodeView(node: $0) }
    }
}
