import AegisCore
import AegisFitness
import AegisScene
import SwiftUI

/// Runs a local tile's actions: the plugins in this app (`LocalSurface`),
/// with no gateway in between.
@MainActor
final class LocalSceneTarget: SceneActionTarget {
    let surface: LocalSurface

    init(surface: LocalSurface) {
        self.surface = surface
    }

    func activate(actionID: String, widgetID: String?, plugin: Bool, form: [String: String]?) {
        guard let widgetID else { return }
        Task { await surface.press(tileID: widgetID, actionID: actionID, form: form) }
    }

    func setSlider(widgetID: String, nodeID: String, value: Double) -> Bool {
        Task { await surface.slide(tileID: widgetID, nodeID: nodeID, value: value) }
        return true
    }

    /// What a list on a local tile needs to run its rows' actions: the row
    /// states and the undo window are this surface's own (LocalSurface.rows),
    /// and there are no approvals.
    func listLive(tileID: String) -> SceneListLive {
        let surface = surface
        return SceneListLive(
            states: { nodeID in surface.rows.states(widgetID: tileID, nodeID: nodeID, gateway: [:]) },
            undoable: { nodeID in surface.rows.undoable(widgetID: tileID, nodeID: nodeID, now: Date()) },
            notice: { nodeID in
                if let row = surface.rows.notice, row.key.widgetID == tileID, row.key.nodeID == nodeID { return row.text }
                return surface.notice
            },
            run: { nodeID, item, action, option, text, form in
                Task {
                    await surface.runRow(
                        tileID: tileID, listID: nodeID, itemID: item.id, actionID: action.id, option: option, input: text,
                        form: form, action: action)
                }
            },
            compose: { nodeID, text in
                Task { await surface.compose(tileID: tileID, listID: nodeID, text: text) }
                return true
            },
            undo: { opID in surface.undo(opID: opID) },
            openSheet: { nodeID, item in
                Task { await surface.openRow(tileID: tileID, listID: nodeID, itemID: item.id) }
            },
            openButtonSheet: { actionID, _ in
                Task { await surface.press(tileID: tileID, actionID: actionID) }
            },
            askApproval: nil)
    }
}

/// One local tile's scene, drawn by the same renderer as a gateway's tile.
struct LocalTileScene: View {
    let tile: LocalSurface.Tile
    let target: LocalSceneTarget
    let busy: Set<String>
    var inSheet = false

    var body: some View {
        if let root = tile.root {
            SceneNodeView(node: root)
                .equatable()
                .environment(\.sceneAction, SceneAction(target: target, widgetID: tile.id))
                .environment(\.sceneActionsEnabled, true)
                .environment(\.sceneBusyActions, Set(busy.compactMap { key in
                    key.hasPrefix(tile.id + "/") ? String(key.dropFirst(tile.id.count + 1)) : nil
                }))
                .environment(\.sceneListLive, target.listLive(tileID: tile.id))
                .environment(\.sceneListInSheet, inSheet)
        } else if let error = tile.error {
            Text(error).font(Theme.body(12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        } else {
            HUDLabel(text: "Loading", color: Theme.faint).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The plugins' tiles of one page, drawn from the plugins in this app:
/// drawn at once, kept current every five minutes while on screen, and a
/// sheet over them when a row or button opens one.
public struct LocalTilesView: View {
    @ObservedObject var surface: LocalSurface
    /// Above the tiles, scrolling with them.
    private let top: AnyView?
    /// Pulled down: what is new in the app's stores and Apple Health, first.
    private let refresh: () async -> Void
    @State private var target: LocalSceneTarget
    /// Two columns on an iPad, where each is as wide as a phone's screen.
    @State private var twoColumns = false

    public init(surface: LocalSurface, top: AnyView? = nil, refresh: @escaping () async -> Void = {}) {
        self.surface = surface
        self.refresh = refresh
        self.top = top
        _target = State(initialValue: LocalSceneTarget(surface: surface))
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                if let notice = surface.notice {
                    HUDPanel(title: "Not done", tint: Theme.warn, onClose: { surface.clearNotice() }) {
                        Text(notice).font(Theme.body(12)).foregroundStyle(Theme.text)
                    }
                }
                if let top { top }
                if twoColumns {
                    HStack(alignment: .top, spacing: 12) {
                        column(0)
                        column(1)
                    }
                } else {
                    ForEach(surface.tiles) { panel($0) }
                }
            }
            // The page's margin is its window's (HealthRoot).
            .padding(.vertical, 12)
        }
        .onGeometryChange(for: Bool.self) { HealthLayout.possible && $0.size.width >= Theme.scaled(680) } action: { twoColumns = $0 }
        .refreshable {
            await refresh()
            await surface.start()
        }
        .task {
            surface.setVisible(true)
            await surface.start()
        }
        .onDisappear { surface.setVisible(false) }
        .sheet(item: Binding(get: { surface.sheet }, set: { if $0 == nil { surface.closeSheet() } })) { sheet in
            LocalSheet(surface: surface, sheet: sheet, target: target)
        }
    }

    /// Every other tile, so that the first ones stay at the top.
    private func column(_ side: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(surface.tiles.enumerated()).filter { $0.offset % 2 == side }.map(\.element)) { panel($0) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func panel(_ tile: LocalSurface.Tile) -> some View {
        HUDPanel(title: tile.title, detail: tile.detail) {
            LocalTileScene(tile: tile, target: target, busy: surface.busy)
        }
    }
}

/// What a plugin draws for a row or a button of a tile, in the size every
/// sheet of details is (DetailSheetSize).
private struct LocalSheet: View {
    @ObservedObject var surface: LocalSurface
    let sheet: LocalSurface.Tile
    let target: LocalSceneTarget
    @State private var contentHeight: CGFloat?

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                HUDPanel(title: sheet.title, detail: sheet.detail, onClose: { surface.closeSheet() }) {
                    LocalTileScene(tile: sheet, target: target, busy: surface.busy, inSheet: true)
                }
                .padding(14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { Measure.set(&contentHeight, to: $0, site: "local sheet height") }
            }
        }
        .detailSheet(content: contentHeight)
    }
}
