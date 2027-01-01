import AegisAnatomy
import AegisDesign
import SwiftUI

// How an exercise is done and what it works, wherever an exercise is
// shown. An exercise without a drawing (one of the owner's own that is
// like no standard one) keeps the symbol of its equipment.

extension Exercise {
    var drawing: ExerciseGuide.Move? {
        ExerciseGuide.shared?.move(name: name, equipment: equipment.rawValue, sourceRef: sourceRef)
    }
}

enum DrawingTint {
    /// The muscles an exercise is for, and the ones that help.
    static let main = Palette.accent
    static let also = Palette.info
}

/// The drawing in the session's card: open until the first set is logged,
/// then out of the way, unless it was opened or closed by hand.
enum DrawingFold {
    static func isOpen(logged: Int, byHand: Bool?) -> Bool { byHand ?? (logged == 0) }
}

/// The start of a row: the exercise's main muscles, close by.
struct ExerciseTile: View {
    let exercise: Exercise?
    var tint: Color = TrainingTint.load

    static let size: CGFloat = 46
    /// How much of the body's height is seen: a shoulder or a thigh is
    /// then large enough to know.
    static let part: CGFloat = 0.307

    var body: some View {
        if let move = exercise?.drawing {
            BodyView(FigureWork(move), height: Self.part)
                .padding(1)
                .frame(width: Self.size, height: Self.size)
                .background(FigureView.background)
                .clipShape(Chamfer(cut: 6))
                .overlay(Chamfer(cut: 6).strokeBorder(tint.opacity(0.35), lineWidth: 1))
                .padding(.vertical, 4)
                .accessibilityHidden(true)
        } else {
            TIconTile(symbol: TrainingIcon.equipment(exercise?.equipment ?? .other), tint: tint)
                .frame(minWidth: Self.size)
        }
    }
}

/// "chest" in the main colour, "triceps, front shoulders" in the other.
struct MuscleKey: View {
    let main: String
    let also: String
    /// They are muscles' names, not "main work" and "also works".
    let named: Bool

    init(_ move: ExerciseGuide.Move) {
        (main, also, named) = (ExerciseGuide.words(move.main), ExerciseGuide.words(move.also), true)
    }

    /// For a drawing of a whole routine: what the colours mean.
    init(routine work: FigureWork) {
        (main, also, named) = ("main work", work.also.isEmpty ? "" : "also works", false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            line(main, DrawingTint.main, "Main")
            if !also.isEmpty { line(also, DrawingTint.also, "Also works") }
        }
    }

    private func line(_ text: String, _ tint: Color, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Rectangle().fill(tint).frame(width: 8, height: 8)
            Text(text).font(TrainingStyle.body(12)).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(named ? "\(label): \(text)" : text)
    }
}

/// The drawing in the card of the exercise in hand: the figure at work
/// beside the lit muscles, or folded to one row.
struct SessionDrawing: View {
    let move: ExerciseGuide.Move
    let isOpen: Bool
    /// Something covers the card.
    var covered = false
    let fold: (Bool) -> Void
    let show: () -> Void

    @Environment(\.trainingColumns) private var sideBySide
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let work = FigureWork(move)
        if isOpen {
            let height: CGFloat = sideBySide ? 260 : 176
            VStack(alignment: .leading, spacing: 0) {
                Button(action: show) {
                    HStack(spacing: 0) {
                        FigureView(move, play: FigurePlay(playing: !still && !covered))
                        BodyView(work, height: 0.737).frame(width: height * 0.64)
                    }
                    .frame(height: height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .stage()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("How the \(move.name) is done")
                .accessibilityHint("Opens it large, to turn and to slow down")
                .accessibilityAddTraits(.isButton)
                HStack(alignment: .center, spacing: 8) {
                    MuscleKey(move)
                    Spacer(minLength: 0)
                    TIconButton(symbol: "chevron.up", label: "Hide the drawing", tint: Palette.dim, size: 36) { fold(false) }
                }
                .padding(.top, 4)
            }
        } else {
            HStack(spacing: 10) {
                Button(action: show) {
                    HStack(spacing: 10) {
                        BodyView(work, height: ExerciseTile.part)
                            .frame(width: ExerciseTile.size, height: ExerciseTile.size)
                            .background(FigureView.background)
                            .clipShape(Chamfer(cut: 6))
                            .overlay(Chamfer(cut: 6).strokeBorder(Palette.line, lineWidth: 1))
                        MuscleKey(move)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens how the \(move.name) is done")
                TButton("Show", tint: Palette.dim, icon: "chevron.down") { fold(true) }
                    .accessibilityLabel("Show the drawing")
            }
        }
    }
}

extension View {
    /// A dark stage from edge to edge of the panel it is in.
    fileprivate func stage() -> some View {
        background(FigureView.background)
            .overlay(alignment: .top) { TRule() }
            .overlay(alignment: .bottom) { TRule() }
            .padding(.horizontal, -13)
    }
}

/// The figure large: a finger turns it, and it can be stopped, slowed and
/// moved by hand.
struct MovementPlayer: View {
    let move: ExerciseGuide.Move
    var height: CGFloat = 336

    @StateObject private var clock = FigureClock()
    @State private var playing: Bool?
    @State private var slow = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let playing = playing ?? !still
        VStack(spacing: 10) {
            FigureView(move, play: FigurePlay(playing: playing, rate: slow ? 0.5 : 1, turns: true), clock: clock)
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 5) {
                        Image(systemName: "rotate.3d").font(TrainingStyle.icon(11))
                        TLabel("Drag to turn", color: Palette.dim, size: 9)
                    }
                    .foregroundStyle(Palette.dim)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .stage()
            HStack(spacing: 8) {
                TIconButton(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play") { self.playing = !playing }
                TButton("Half speed", tint: slow ? Palette.accent : Palette.dim, prominent: slow) { slow.toggle() }
                    .accessibilityAddTraits(slow ? .isSelected : [])
                MovementSlider(clock: clock) { self.playing = false }
            }
        }
    }
}

/// Its own view, so that the clock lays out nothing but this.
private struct MovementSlider: View {
    @ObservedObject var clock: FigureClock
    let took: () -> Void

    var body: some View {
        Slider(value: Binding(get: { clock.position }, set: { clock.seek($0) }), in: 0...1) { began in
            if began { took() }
        }
        .tint(Palette.accent)
        .frame(minHeight: TrainingStyle.minTarget)
        .accessibilityLabel("Position in the movement")
    }
}

/// Front and back with everything an exercise works, in words beside it.
struct MusclesWorked: View {
    let move: ExerciseGuide.Move

    var body: some View {
        let work = FigureWork(move)
        let layout = TextSize.stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(spacing: 2) {
                BodyView(work, side: .front).frame(width: 88, height: 164)
                BodyView(work, side: .back).frame(width: 88, height: 164)
            }
            .background(FigureView.background)
            VStack(alignment: .leading, spacing: 10) {
                part("Main", move.main, DrawingTint.main)
                if !move.also.isEmpty { part("Also works", move.also, DrawingTint.also) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func part(_ title: String, _ areas: [String], _ tint: Color) -> some View {
        let words = ExerciseGuide.words(areas)
        return VStack(alignment: .leading, spacing: 3) {
            TLabel(title, color: tint, size: 10)
            Text(words.prefix(1).uppercased() + words.dropFirst()).font(TrainingStyle.body(14)).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Whose work the figure is made from. The licence asks for it where the
/// figure is shown.
struct DrawingCredit: View {
    var body: some View {
        Text(ExerciseGuide.credit)
            .font(TrainingStyle.mono(9)).foregroundStyle(Palette.faint).tint(Palette.dim)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "How it is done", over the session.
struct MovementSheet: View {
    let name: String
    let move: ExerciseGuide.Move
    let onClose: () -> Void

    var body: some View {
        SheetFrame(title: name, onClose: onClose) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    MovementPlayer(move: move).padding(.horizontal, 13)
                    TPanel(title: "Muscles worked", icon: TrainingIcon.body) { MusclesWorked(move: move) }
                    DrawingCredit()
                }
                .padding(.bottom, 12)
            }
        }
    }
}

/// The same on the exercise's own screen.
struct MovementPanel: View {
    let move: ExerciseGuide.Move

    var body: some View {
        TPanel(title: "How it is done", icon: TrainingIcon.body) {
            MovementPlayer(move: move, height: 260)
            MusclesWorked(move: move)
            DrawingCredit()
        }
    }
}

/// What a whole routine works: front and back beside its name and facts.
struct RoutineBody: View {
    let work: FigureWork

    init?(_ routine: Routine, in snapshot: TrainingSnapshot) {
        let moves = routine.items.compactMap { snapshot.exercise($0.exerciseID)?.drawing }
        guard !moves.isEmpty else { return nil }
        work = FigureWork(moves)
    }

    var body: some View {
        HStack(spacing: 0) {
            BodyView(work, side: .front).frame(width: 80, height: 150)
            BodyView(work, side: .back).frame(width: 80, height: 150)
        }
        .background(FigureView.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Works \(ExerciseGuide.words(work.main.sorted()))")
        .accessibilityAddTraits(.isImage)
    }
}
