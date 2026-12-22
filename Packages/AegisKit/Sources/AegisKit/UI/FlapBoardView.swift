import AegisCore
import SwiftUI

/// A `flapboard` node: a split-flap board that flips to what it is given.
///
/// A change is animated only while the board is where the user can see
/// it. One that arrives on a home page scrolled away, or with the window
/// out of view, waits: the board flips when it is next looked at.
struct FlapBoardNodeView: View {
    let node: SceneNode

    var body: some View {
        if let spec = FlapBoardSpec(node) {
            // A board to write on (FlapComposeView.swift).
            if let compose = FlapComposeSpec(node), let nodeID = node.string("id"), !nodeID.isEmpty {
                FlapComposeView(spec: spec, compose: compose, nodeID: nodeID)
            } else {
                FlapBoardLive(spec: spec)
            }
        }
    }
}

/// What a board shows and the flip it is in the middle of, kept apart from
/// the view so that it can be tested.
struct FlapBoardState: Equatable {
    /// What the board shows when nothing is moving. Nil before it has
    /// shown anything: the first board flips in from blank.
    var shown: [Int]?
    var run: FlapRun?

    /// Brings the board to `cells`, which only happens in view: out of
    /// view the board stays as it was and the change is flipped to when it
    /// comes back. Returns the run to sound, when one starts.
    mutating func sync(to cells: [Int], inView: Bool, reduceMotion: Bool, now: Double) -> FlapRun? {
        guard inView else { return nil }
        // Already turning to these cells.
        if let run, run.to == cells { return nil }
        let blank = [Int](repeating: FlapCode.blank, count: cells.count)
        var current = run?.codes(at: now) ?? shown ?? blank
        // Another size of board: nothing of the old one carries over.
        if current.count != cells.count { current = blank }
        guard current != cells else {
            if shown != cells { shown = cells }
            return nil
        }
        if reduceMotion {
            run = nil
            shown = cells
            return nil
        }
        let next = FlapRun(from: current, to: cells, start: now)
        shown = current
        run = next
        return next
    }

    /// The board went out of view in the middle of a flip: the flip is
    /// over, and the board is what it was turning to. Returns the run that
    /// ended, whose sound must stop.
    mutating func leave() -> FlapRun? {
        guard let ended = run else { return nil }
        shown = ended.to
        run = nil
        return ended
    }

    /// `ended` ran to its end.
    mutating func finish(_ ended: FlapRun) {
        guard run == ended else { return }
        shown = ended.to
        run = nil
    }
}

/// A board that flips to the cells it is given, with its caption.
///
/// It moves and sounds only where it is being looked at: on the home page
/// in view, in a window that can be seen and is the one in use, with
/// nothing drawn over it. Anywhere else a flip under way ends at once and
/// silently, and a change waits to be flipped to.
struct FlapBoardLive: View {
    let spec: FlapBoardSpec

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @Environment(\.windowFocused) private var windowFocused

    @State private var board = FlapBoardState()
    @State private var detailOpen = false

    var body: some View {
        Group {
            let inView = pageInView && windowInView && windowFocused
            VStack(alignment: .leading, spacing: 8) {
                FlapBoardView(
                    rows: spec.rows, cols: spec.cols, device: spec.device,
                    cells: board.shown ?? FlapBoardView.blank(spec), run: inView ? board.run : nil)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("Board, \(spec.rows) rows of \(spec.cols)")
                    .accessibilityValue(spec.spoken)
                if let caption = spec.caption {
                    Text(verbatim: caption)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if spec.detail != nil { detailOpen = true } }
            .popover(isPresented: $detailOpen) {
                ScrollView {
                    MarkdownView(text: spec.detail ?? "", color: Theme.text)
                        .padding(16)
                        .frame(maxWidth: 420, alignment: .leading)
                }
                .frame(minWidth: 260, minHeight: 80)
                .background(Theme.deep)
                .presentationCompactAdaptation(.sheet)
            }
            .onAppear { sync(spec, inView: inView) }
            .onChange(of: spec.cells) { _, _ in sync(spec, inView: inView) }
            .onChange(of: inView) { _, now in
                if now { sync(spec, inView: true) } else { leave() }
            }
            // The run is over: the board is what it was turning to.
            .task(id: board.run) {
                guard let run = board.run else { return }
                let wait = run.end - Date().timeIntervalSinceReferenceDate
                if wait > 0 {
                    do { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) } catch { return }
                }
                board.finish(run)
            }
            .onDisappear { leave() }
            .keepsHomePage(board.shown != nil)
        }
    }

    /// Brings the board to the node's cells, flipping when it can be seen.
    private func sync(_ spec: FlapBoardSpec, inView: Bool) {
        var next = board
        let run = next.sync(
            to: spec.cells, inView: inView, reduceMotion: reduceMotion, now: Date().timeIntervalSinceReferenceDate)
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) { board = next }
        } else {
            board = next
        }
        if let run { FlapSound.shared.play(run) }
    }

    private func leave() {
        if let ended = board.leave() { FlapSound.shared.stop(ended) }
    }
}

/// The board itself: a dark housing and a grid of flaps, drawn in one
/// canvas. With a `run` it is drawn again for every frame until the run
/// ends; without one it is drawn once.
struct FlapBoardView: View {
    let rows: Int
    let cols: Int
    var device: FlapBoardSpec.Device = .note
    /// The settled board, `rows * cols` codes.
    let cells: [Int]
    var run: FlapRun?

    static func blank(_ spec: FlapBoardSpec) -> [Int] {
        [Int](repeating: FlapCode.blank, count: spec.rows * spec.cols)
    }

    var body: some View {
        Group {
            if let run {
                TimelineView(.animation) { timeline in
                    FlapBoardStill(
                        rows: rows, cols: cols, device: device, cells: cells, run: run,
                        time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                // Cross-fades when the cells change inside an animation
                // (Reduce Motion).
                FlapBoardStill(rows: rows, cols: cols, device: device, cells: cells)
                    .id(cells)
                    .transition(.opacity)
            }
        }
    }
}

/// The board at one moment of a run, or settled without one.
struct FlapBoardStill: View {
    let rows: Int
    let cols: Int
    var device: FlapBoardSpec.Device = .note
    var cells: [Int] = []
    var run: FlapRun?
    var time: Double = 0

    // The mock-up's proportions, in units of its own points: a flap 20 by
    // 30, 3 between columns and 5 between rows, in a housing padded 7 and 9.
    private enum Metric {
        static let flap = CGSize(width: 20, height: 30)
        static let gap = CGSize(width: 3, height: 5)
        static let pad = CGSize(width: 7, height: 9)
        static let glyph: CGFloat = 17
        /// A flap is drawn no wider than this many points, however wide
        /// the tile.
        static let widest: CGFloat = 40
    }

    private var units: CGSize {
        CGSize(
            width: Metric.pad.width * 2 + CGFloat(cols) * Metric.flap.width + CGFloat(cols - 1) * Metric.gap.width,
            height: Metric.pad.height * 2 + CGFloat(rows) * Metric.flap.height + CGFloat(rows - 1) * Metric.gap.height)
    }

    var body: some View {
        let units = units
        canvas
            .aspectRatio(units.width / units.height, contentMode: .fit)
            .frame(maxWidth: units.width * Metric.widest / Metric.flap.width)
    }

    private var canvas: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let unit = size.width / units.width
            let housing = RoundedRectangle(cornerRadius: 6 * unit, style: .continuous)
                .path(in: CGRect(origin: .zero, size: size))
            context.fill(housing, with: .color(FlapPaint.housing))
            context.stroke(housing, with: .color(FlapPaint.rim), lineWidth: 1)

            var faces: [Int: GraphicsContext.ResolvedText] = [:]
            func glyph(_ code: Int) -> GraphicsContext.ResolvedText? {
                if let made = faces[code] { return made }
                let text: Text
                switch FlapCode.face(code, device: device) {
                case .glyph(let character):
                    text = Text(verbatim: String(character)).foregroundColor(FlapPaint.ink)
                case .heart:
                    text = Text(Image(systemName: "heart.fill")).foregroundColor(FlapPaint.heart)
                case .blank, .fill:
                    return nil
                }
                let made = context.resolve(text.font(.system(size: Metric.glyph * unit, weight: .semibold)))
                faces[code] = made
                return made
            }
            /// One whole flap face, both halves, in `rect`.
            func face(_ code: Int, in rect: CGRect, on context: GraphicsContext) {
                let shape = Path(roundedRect: rect, cornerRadius: 2 * unit)
                if case .fill(let fill) = FlapCode.face(code, device: device) {
                    context.fill(shape, with: .color(FlapPaint.fill(fill)))
                } else {
                    context.fill(shape, with: .color(FlapPaint.flap))
                    if let glyph = glyph(code) {
                        context.draw(glyph, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                    }
                }
            }
            /// The top or bottom half of a face, hinged on the split and
            /// turned so that it is `height` of its own height (1 flat, 0
            /// edge on), with `shade` of black over it.
            func half(_ code: Int, in rect: CGRect, top: Bool, height: CGFloat, shade: Double) {
                guard height > 0.01 else { return }
                var turned = context
                turned.translateBy(x: 0, y: rect.midY)
                turned.scaleBy(x: 1, y: height)
                turned.translateBy(x: 0, y: -rect.midY)
                let part = CGRect(x: rect.minX, y: top ? rect.minY : rect.midY, width: rect.width, height: rect.height / 2)
                turned.clip(to: Path(part))
                face(code, in: rect, on: turned)
                if shade > 0 {
                    turned.fill(Path(part), with: .color(.black.opacity(shade)))
                }
            }

            let width = Metric.flap.width * unit, height = Metric.flap.height * unit
            for index in 0..<(rows * cols) {
                let rect = CGRect(
                    x: (Metric.pad.width + CGFloat(index % cols) * (Metric.flap.width + Metric.gap.width)) * unit,
                    y: (Metric.pad.height + CGFloat(index / cols) * (Metric.flap.height + Metric.gap.height)) * unit,
                    width: width, height: height)
                let settled = index < cells.count ? cells[index] : FlapCode.blank
                let cell = run.flatMap { index < $0.from.count ? $0.cell(index, at: time) : nil }
                if let cell, cell.moving {
                    // The new flap's top is uncovered as the old top falls;
                    // the old bottom shows until the falling flap, now
                    // showing the new bottom, comes down over it.
                    half(cell.code, in: rect, top: true, height: 1, shade: 0)
                    half(cell.previous, in: rect, top: false, height: 1, shade: 0)
                    let turn = cell.fraction * .pi
                    if cell.fraction < 0.5 {
                        half(cell.previous, in: rect, top: true, height: CGFloat(cos(turn)), shade: 0.55 * cell.fraction * 2)
                    } else {
                        half(cell.code, in: rect, top: false, height: CGFloat(-cos(turn)), shade: 0.55 * (1 - cell.fraction) * 2)
                    }
                } else {
                    face(cell?.code ?? settled, in: rect, on: context)
                }
                // The split between the halves, and the flap's own edge.
                let split = CGRect(x: rect.minX, y: rect.midY - max(0.5, 0.4 * unit), width: rect.width, height: max(1, 0.8 * unit))
                context.fill(Path(split), with: .color(FlapPaint.split))
                context.stroke(
                    Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2 * unit),
                    with: .color(.white.opacity(0.04)), lineWidth: 1)
            }
        }
    }
}

/// The board's own colors: it is a picture of a thing, so these are fixed
/// and not the theme's.
enum FlapPaint {
    static let housing = Color(red: 0x05 / 255, green: 0x06 / 255, blue: 0x08 / 255)
    static let rim = Color(red: 0x26 / 255, green: 0x2A / 255, blue: 0x31 / 255)
    static let flap = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1D / 255)
    static let ink = Color(red: 0xF1 / 255, green: 0xEE / 255, blue: 0xE6 / 255)
    static let heart = Color(red: 0xE2 / 255, green: 0x57 / 255, blue: 0x4C / 255)
    static let split = Color(red: 0x05 / 255, green: 0x06 / 255, blue: 0x08 / 255).opacity(0.85)

    static func fill(_ fill: FlapCode.Fill) -> Color {
        switch fill {
        case .red: return Color(red: 0xD8 / 255, green: 0x45 / 255, blue: 0x3C / 255)
        case .orange: return Color(red: 0xEE / 255, green: 0x8A / 255, blue: 0x2F / 255)
        case .yellow: return Color(red: 0xF0 / 255, green: 0xC2 / 255, blue: 0x3A / 255)
        case .green: return Color(red: 0x43 / 255, green: 0xA8 / 255, blue: 0x62 / 255)
        case .blue: return Color(red: 0x3A / 255, green: 0x82 / 255, blue: 0xD6 / 255)
        case .violet: return Color(red: 0x7D / 255, green: 0x55 / 255, blue: 0xC7 / 255)
        case .white: return ink
        }
    }
}
