import AegisCore
import AegisScene
import Foundation

/// The demo under load (`--demo-load` beside `--demo`): a canvas and a home
/// screen several times the size of the demo's, and replies that stream
/// one after another with tool calls in them. Nothing leaves the device;
/// the frames are made here and go the way a gateway's do.
///
/// It is what performance work is measured against when no gateway is at
/// hand: sitting still it shows what the interface costs with a full
/// window, and streaming it shows what each frame costs (see
/// docs/performance.md).
extension AppModel {
    /// How many times over the demo's canvas and home tiles are shown.
    static let demoLoadCopies = 6

    func loadDemoLoad() {
        guard demoMode else { return }
        if var op = DemoContent.surface, let root = op.canvas?.root {
            op.canvas?.root = Self.repeated(root, copies: Self.demoLoadCopies)
            var canvas = SurfaceState()
            canvas.apply(op)
            surface = canvas
        }
        var op = DemoContent.home(now: Date())
        let tiles = op.widgets ?? []
        for copy in 1..<Self.demoLoadCopies {
            op.widgets = (op.widgets ?? []) + tiles.map { tile in
                var next = tile
                next.id = "\(tile.id)-load\(copy)"
                return next
            }
        }
        var board = SurfaceState()
        board.apply(op)
        home = board
        // A conversation as long as a working day's: every change that
        // builds the conversation again goes over all of it.
        items = Self.demoLoadHistory(messages: Self.demoLoadMessages)
        // What was measured goes to standard output every half minute,
        // from after the window has settled: a run from a terminal or a
        // script reads it there. All of it is the demo's own.
        demoLoadReport?.cancel()
        demoLoadReport = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            self?.resetDiagnostics()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                guard let self else { return }
                print("=== demo load ===")
                print(Self.diagnosticsText(
                    Perf.registry.snapshot(), turns: self.diagnosticTurns, underWay: self.diagnosticTurnsUnderWay))
                fflush(stdout)
            }
        }
        demoLoadTask?.cancel()
        demoLoadTask = Task { @MainActor [weak self] in
            var turn = 0
            while !Task.isCancelled {
                turn += 1
                guard let self else { return }
                await self.streamDemoTurn(turn)
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }

    /// One reply of about forty seconds: a delta every 37 ms and a tool
    /// call every half second, as a busy turn has them.
    private func streamDemoTurn(_ turn: Int) async {
        let request = "demo-load-\(turn)"
        // The thread on screen, whether or not the demo gave it a session.
        let key = sessionKey ?? ""
        // The agent changes a tile now and then: the home screen must show
        // it (its body count in the report goes up by one a turn).
        if var tile = home.widgets.first {
            tile.title = "Turn \(turn)"
            putHomeTileLocally(tile)
        }
        feedDemo(#"{"type":"stream_start","session_key":"\#(key)","request_id":"\#(request)"}"#)
        var text = ""
        for step in 0..<1080 {
            if Task.isCancelled { return }
            let word = step % 12 == 11 ? "steps.\n\n" : "word\(step % 7) "
            text += word
            let delta = word.replacingOccurrences(of: "\n", with: "\\n")
            feedDemo(#"{"type":"stream_delta","session_key":"\#(key)","request_id":"\#(request)","delta":"\#(delta)"}"#)
            if step % 13 == 0 {
                let kind = (step / 13) % 2 == 0 ? "start" : "complete"
                feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"\#(request)","tool_name":"Read","event_type":"\#(kind)","seq":\#(step)}"#)
            }
            do { try await Task.sleep(nanoseconds: 37_000_000) } catch { return }
        }
        let content = text.replacingOccurrences(of: "\n", with: "\\n")
        feedDemo(#"{"type":"stream_end","session_key":"\#(key)","request_id":"\#(request)","content":"\#(content)","message_id":"demo-load-m\#(turn)"}"#)
    }

    /// How many earlier messages the conversation opens with.
    static let demoLoadMessages = 160

    /// Questions and answers with what answers have: headings, lists,
    /// a table, code. Invented, the same every time.
    static func demoLoadHistory(messages: Int) -> [ChatItem] {
        (0..<messages).map { index in
            if index % 2 == 0 {
                return ChatItem(role: .user, text: "Question \(index / 2 + 1): how is service alpha doing, and what changed since the last look?")
            }
            let n = index / 2 + 1
            let answer = """
            ## Answer \(n)

            Mostly healthy. **p99** is at \(150 + n) ms and the `worker` pod restarted \(n % 5) times.

            1. Deploy v2.\(n).1 went out at 19:\(String(format: "%02d", n % 60))
            2. The cache was resized
               - about \(600 + n) Mi at start
               - evictions fell

            | Option | Risk |
            | --- | --- |
            | Roll back | Low |
            | Raise the limit | Medium |

            ```bash
            kubectl rollout undo deploy/worker --to-revision=\(n)
            ```

            > Rolling back clears it; raising the limit keeps the release.
            """
            return ChatItem(role: .assistant, text: answer)
        }
    }

    func feedDemo(_ json: String) {
        guard let frame = try? WireCodec.decode(Data(json.utf8)) else {
            assertionFailure("a demo frame that does not decode")
            return
        }
        route(frame)
    }

    /// A column of `copies` of a canvas.
    static func repeated(_ root: JSONValue, copies: Int) -> JSONValue {
        .object([
            "type": .string("stack"), "axis": .string("v"), "gap": .number(14),
            "children": .array(Array(repeating: root, count: max(1, copies))),
        ])
    }
}
