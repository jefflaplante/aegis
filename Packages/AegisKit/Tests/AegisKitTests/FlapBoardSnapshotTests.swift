#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import AegisKit

final class FlapBoardTests: XCTestCase {
    /// The demo's messages are three lines of fifteen, and differ, so the
    /// board flips.
    func testTheDemoBoardIsThreeMessages() throws {
        var seen: [[Int]] = []
        for index in 0..<DemoBoard.messages.count {
            let widget = DemoBoard.widget(showing: index)
            let spec = try XCTUnwrap(FlapBoardSpec(try XCTUnwrap(SceneNode(widget.root))))
            XCTAssertEqual(spec.rows, 3)
            XCTAssertEqual(spec.cols, 15)
            XCTAssertNotNil(spec.caption)
            XCTAssertFalse(seen.contains(spec.cells))
            seen.append(spec.cells)
            for line in DemoBoard.messages[index].lines { XCTAssertLessThanOrEqual(line.count, 15, line) }
        }
        XCTAssertEqual(DemoBoard.row("h"), [Int](repeating: 0, count: 7) + [62] + [Int](repeating: 0, count: 7))
        XCTAssertEqual(DemoBoard.widget(showing: 3).root, DemoBoard.widget(showing: 0).root)
        XCTAssertTrue(DemoContent.homePages.contains(DemoBoard.page))
    }

    /// The Board page has the plugin's five tiles, the board two columns
    /// wide and first, and a Compose tile whose field can be read.
    func testTheDemoBoardPage() throws {
        let tiles = try XCTUnwrap(DemoContent.home(now: Date()).widgets).filter { $0.page == DemoBoard.page.id }
            .sorted { ($0.order ?? 0) < ($1.order ?? 0) }
        XCTAssertEqual(tiles.map(\.id), [
            "plugin.vesta.board", "plugin.vesta.compose", "plugin.vesta.next", "plugin.vesta.jules", "plugin.vesta.history",
        ])
        XCTAssertEqual(tiles[0].span, 2)
        for tile in tiles { XCTAssertNotNil(SceneNode(tile.root), tile.id) }
        let compose = try XCTUnwrap(SceneNode(tiles[1].root)?.children.first)
        let spec = try XCTUnwrap(FlapComposeSpec(compose))
        XCTAssertEqual(spec.actions.map(\.id), ["send", "save", "later", "discard"])
        XCTAssertFalse(spec.actions.contains(where: \.unusable))
        // Save and Schedule add a row to their lists.
        let saved = DemoBoard.adding(DemoBoard.row("taco night\nat 7", subtitle: "Saved"), toList: "saved", in: tiles[1].root)
        let list = try XCTUnwrap(SceneNode(saved)?.children.last)
        XCTAssertEqual(ListSpec(list).items.first?.title, "TACO NIGHT / AT 7")
        XCTAssertEqual(ListSpec(list).items.count, 4)
        XCTAssertEqual(DemoBoard.clock("07:30"), "7:30 AM")
        XCTAssertEqual(DemoBoard.clock("22:00"), "10:00 PM")
        // What Send puts on the demo board is the board tile again.
        let sent = DemoBoard.widget(cells: FlapWrap.layOut("hi", rows: 3, cols: 15, align: .left).cells.flatMap { $0 }, caption: "You")
        XCTAssertEqual(FlapBoardSpec(try XCTUnwrap(SceneNode(sent.root)))?.cells.prefix(3), [8, 9, 0])
    }

    /// The setting is this device's, on unless switched off, and a
    /// settings file from before it existed still loads.
    func testTheFlapSoundSetting() throws {
        XCTAssertTrue(AppSettings().flapSound)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"kiosk": true}"#.utf8))
        XCTAssertTrue(old.flapSound)
        XCTAssertTrue(old.kiosk)
        var muted = AppSettings()
        muted.flapSound = false
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(muted)).flapSound)
    }

    /// Every variant of the clack is a sound file the system can play.
    func testTheClackPlays() throws {
        for variant in 0..<FlapClack.variants {
            let player = try AVAudioPlayer(data: FlapClack.wav(variant: variant))
            XCTAssertEqual(player.numberOfChannels, 1)
            XCTAssertEqual(player.duration, Double(FlapClack.samples(variant: variant).count) / Double(FlapClack.sampleRate), accuracy: 0.001)
        }
    }

    /// Renders the board settled, in the middle of a flip and on a tile,
    /// to PNG files. Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
    @MainActor
    func testRenderBoard() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render board snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let first = try XCTUnwrap(FlapBoardSpec(try XCTUnwrap(SceneNode(DemoBoard.widget(showing: 0).root))))
        let second = try XCTUnwrap(FlapBoardSpec(try XCTUnwrap(SceneNode(DemoBoard.widget(showing: 1).root))))

        func board(_ cells: [Int], run: FlapRun? = nil, width: CGFloat = 420) -> some View {
            FlapBoardView(rows: 3, cols: 15, cells: cells, run: run)
                .padding(16)
                .frame(width: width)
                .background(Backdrop())
        }
        try write(board(first.cells), to: out.appendingPathComponent("flap-settled.png"))
        try write(board(first.cells, width: 300), to: out.appendingPathComponent("flap-settled-narrow.png"))
        // Every flap there is, on a board of the largest size.
        let all = (0..<132).map { $0 % FlapCode.count }
        try write(
            FlapBoardView(rows: 6, cols: 22, cells: all).padding(16).frame(width: 640).background(Backdrop()),
            to: out.appendingPathComponent("flap-all-codes.png"))
        try write(
            FlapBoardView(rows: 6, cols: 22, device: .flagship, cells: all).padding(16).frame(width: 640).background(Backdrop()),
            to: out.appendingPathComponent("flap-all-codes-flagship.png"))

        // Stills from one flip, drawn for a fixed moment each.
        let run = FlapRun(from: first.cells, to: second.cells, start: 0)
        for (name, steps) in [("early", 0.3), ("falling", 4.7), ("mid", 12.4), ("late", 30.6)] {
            let still = FlapBoardStill(rows: 3, cols: 15, run: run, time: steps * FlapRun.step)
                .padding(16).frame(width: 420).background(Backdrop())
            try write(still, to: out.appendingPathComponent("flap-flip-\(name).png"))
        }

        // On a tile, with the speaker in its header: the board flips in
        // from blank (silently here), so wait for it to settle.
        FlapSound.shared.enabled = false
        let node = try XCTUnwrap(SceneNode(DemoBoard.widget(showing: 2).root))
        for (name, on) in [("on", true), ("muted", false)] {
            let tile = HUDPanel(
                title: "On the board", trailing: "now", padding: 12,
                accessory: PanelAccessory(symbol: on ? "speaker.wave.2" : "speaker.slash", label: "Sound") {}
            ) {
                FlapBoardNodeView(node: node)
            }
            .padding(16)
            .frame(width: 520)
            .background(Backdrop())
            try writeHosted(tile, size: CGSize(width: 520, height: 260), to: out.appendingPathComponent("flap-tile-\(name).png"))
        }
        // The same in a window a second after it appeared: caught in the
        // middle of flipping in.
        let flipping = HUDPanel(title: "On the board", padding: 12) { FlapBoardNodeView(node: node) }
            .padding(16).frame(width: 520).background(Backdrop())
        try writeHosted(flipping, size: CGSize(width: 520, height: 260), wait: 1.0, to: out.appendingPathComponent("flap-tile-flipping.png"))
    }

    /// Renders a board to write on, empty, with a draft and too long, and
    /// the sheet of a form. Skipped unless AEGIS_SNAPSHOT_DIR names a
    /// directory.
    @MainActor
    func testRenderCompose() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render compose snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        FlapSound.shared.enabled = false
        let blank = Array(repeating: "[" + Array(repeating: "0", count: 15).joined(separator: ",") + "]", count: 3).joined(separator: ",")
        let json = """
        {"type":"flapboard","id":"draft","rows":3,"cols":15,"device":"note","cells":[\(blank)],
         "compose":{"placeholder":"Write a message: 3 lines of 15","text":"","align":"left","rev":1,"actions":[
           {"id":"send","label":"Send","style":"primary","plugin":{"tool":"send","args":{"text":"{{input.text}}"}}},
           {"id":"save","label":"Save","plugin":{"tool":"saved_add","args":{"text":"{{input.text}}"}}},
           {"id":"later","label":"Schedule","form":{"title":"Schedule this message","fields":[
              {"name":"at","label":"Time","kind":"time","default":"07:00"},
              {"name":"repeat","label":"Repeat","kind":"choice","default":"daily","options":[
                {"value":"once","label":"Once"},{"value":"daily","label":"Every day"},
                {"value":"weekdays","label":"Weekdays"},{"value":"weekends","label":"Weekends"}]}]},
            "plugin":{"tool":"schedule_add","args":{"text":"{{input.text}}","at":"{{form.at}}","repeat":"{{form.repeat}}"}}},
           {"id":"discard","label":"Discard","plugin":{"tool":"draft_set","args":{"text":""}}}]}}
        """
        let node = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
        let compose = try XCTUnwrap(FlapComposeSpec(node))
        for (name, text, align) in [
            ("empty", "", FlapAlign.left), ("draft", "taco <3 night\n{red}{orange}{yellow} at 7", .center),
            ("too-long", "this is far too long a message to ever fit on the small board", .left),
        ] {
            FlapDrafts.shared.keep(.init(text: text, align: align, rev: compose.rev), for: "/draft")
            let tile = HUDPanel(title: "Compose", padding: 12) { FlapBoardNodeView(node: node) }
                .environment(\.sceneBoardDemo, SceneBoardDemo { _, _, _, _ in })
                .padding(16)
                .frame(width: 520)
                .background(Backdrop())
            try writeHosted(tile, size: CGSize(width: 520, height: 400), wait: 3.0, to: out.appendingPathComponent("compose-\(name).png"))
        }
        let form = try XCTUnwrap(compose.actions[2].form)
        let sheet = ActionFormSheet(ask: ActionFormAsk(id: "f", form: form, title: "Schedule", button: "Schedule") { _ in })
            .frame(width: 380, height: 300)
        try writeHosted(sheet, size: CGSize(width: 380, height: 300), wait: 0.5, to: out.appendingPathComponent("form-sheet.png"))

        let mail = ActionForm(title: "New message", fields: [
            .init(name: "to", label: "To", kind: .text, placeholder: "name@example.com", email: true),
            .init(name: "cc", label: "Cc", kind: .text, optional: true, email: true),
            .init(name: "subject", label: "Subject", kind: .text),
            .init(name: "text", label: "Message", kind: .text, placeholder: "Write your message", long: true),
        ], submit: "Send")
        FormDrafts.shared.submitted(
            ["to": "sam@acme.example", "cc": "", "subject": "Thursday", "text": "Hi Sam,\n\nThursday at 2 works.\n\nOwner"], for: "mail")
        for (name, key) in [("empty", "none"), ("unanswered", "mail")] {
            let sheet = ActionFormSheet(ask: ActionFormAsk(id: name, form: mail, title: "New message", button: "Send", draftKey: key) { _ in })
                .frame(width: 560, height: 660)
            try writeHosted(sheet, size: CGSize(width: 560, height: 660), wait: 0.5, to: out.appendingPathComponent("mail-form-\(name).png"))
        }
        FormDrafts.shared.drop("mail")
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, wait: TimeInterval = 4.5, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    @MainActor
    private func write<Content: View>(_ view: Content, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "ImageRenderer produced no image")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
