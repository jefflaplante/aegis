#if os(macOS)
import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The demo's Styles page: its scenes decode, name only devices the demo
/// has, and every icon name has a symbol this system can draw. With
/// AEGIS_SNAPSHOT_DIR set, each tile is also rendered to a PNG file so the
/// styles can be reviewed without launching an app.
final class EntityStyleSnapshotTests: XCTestCase {
    private func widgets() throws -> [SurfaceWidget] {
        try JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoEntityStyles.widgets)]".utf8))
    }

    private func entityNodes(_ node: SceneNode) -> [SceneNode] {
        (node.type == EntityNodeSpec.nodeType ? [node] : []) + node.children.flatMap(entityNodes)
    }

    func testStylesPageShowsEveryStyleAndBothControlSets() throws {
        let known = Set(DemoEntities.snapshot.entities.map(\.id))
        var styles = Set<EntityStyle>()
        var controls = Set<EntityControlSet>()
        var icons = 0
        for widget in try widgets() {
            XCTAssertEqual(widget.page, DemoEntityStyles.page.id)
            for node in entityNodes(try XCTUnwrap(SceneNode(widget.root))) {
                let spec = try XCTUnwrap(EntityNodeSpec(node), "\(widget.id): not an entity node")
                XCTAssertTrue(known.contains(spec.entity), "\(spec.entity) is not a demo device")
                if let name = node.string("icon") {
                    XCTAssertNotNil(spec.icon, "\(name) is not an icon name")
                    icons += 1
                }
                styles.insert(spec.style)
                controls.insert(spec.control)
            }
        }
        XCTAssertEqual(styles, Set(EntityStyle.allCases))
        XCTAssertEqual(controls, Set(EntityControlSet.allCases))
        XCTAssertGreaterThan(icons, 0)
    }

    func testEveryIconNameHasASymbolThisSystemDraws() {
        for name in EntityIconName.allCases {
            for active in [false, true] {
                let symbol = name.symbol(active: active)
                XCTAssertNotNil(
                    NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "\(name.rawValue): no symbol \(symbol)")
            }
        }
    }

    @MainActor
    func testRenderStyles() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the entity styles.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let model = AppModel()
        model.loadDemo()
        for widget in try widgets() {
            let root = try XCTUnwrap(SceneNode(widget.root))
            let wide = (widget.span ?? 1) > 1
            let size = CGSize(width: wide ? 760 : 380, height: wide ? 420 : 640)
            let tile = VStack(alignment: .leading, spacing: 10) {
                HUDLabel(text: widget.title ?? widget.id, color: Theme.dim, size: 10)
                SceneNodeView(node: root)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Backdrop())
            .environment(\.entityModel, model)
            try writeHosted(tile, size: size, to: out.appendingPathComponent("entity-\(widget.id).png"))
        }
        // The card a held tile opens, for a thermostat and a light.
        for id in ["climate.hallway", "light.kitchen_ceiling", "cover.office_blind"] {
            let card = LiveEntity(
                spec: EntityNodeSpec(entity: id), tone: nil, model: model, hub: model.entityHub, card: true)
                .frame(width: 440, height: 420)
                .background(Backdrop())
            let name = id.replacingOccurrences(of: ".", with: "-")
            try writeHosted(card, size: CGSize(width: 440, height: 420), to: out.appendingPathComponent("entity-card-\(name).png"))
        }
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
