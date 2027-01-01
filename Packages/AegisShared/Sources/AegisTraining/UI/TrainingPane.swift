import AegisDesign
import SwiftUI

/// The Training pane. It reads the store on this device and nothing else:
/// it is drawn at once, with or without a gateway.
public struct TrainingPane: View {
    @ObservedObject private var model: TrainingModel
    private let bleed: CGFloat

    /// `bleed`: how far the session's header and bottom bar run past the
    /// pane's sides. Nil where the pane fills the window, 0 beside
    /// something else.
    public init(model: TrainingModel, bleed: CGFloat? = nil) {
        self.model = model
        self.bleed = bleed ?? SessionView.barBleed
    }

    public var body: some View {
        if TrainingColumns.possible {
            GeometryReader { room in
                pane.environment(\.trainingColumns, TrainingColumns.fit(width: room.size.width))
            }
            .environment(\.trainingBleed, bleed)
        } else {
            pane.environment(\.trainingBleed, bleed)
        }
    }

    private var pane: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = model.problem {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: TrainingIcon.caution).font(TrainingStyle.icon(10)).accessibilityHidden(true)
                    Text(problem).font(TrainingStyle.body(11)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(TrainingTint.caution)
            }
            screen.swipeBack(isEnabled: model.route != nil, model.leaveScreen)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.18), value: model.route)
    }

    @ViewBuilder
    private var screen: some View {
        if let route = model.route { TrainingRouteView(model: model, route: route) } else { TrainingHomeView(model: model) }
    }
}

/// One screen of a model's training: the owner's in the pane, a client's
/// on their page.
struct TrainingRouteView: View {
    @ObservedObject var model: TrainingModel
    let route: TrainingRoute

    var body: some View {
        switch route {
        case .session: SessionView(model: model)
        case .summary(let id): SummaryView(model: model, sessionID: id)
        case .history: HistoryView(model: model)
        case .sessionDetail(let id): SessionDetailView(model: model, sessionID: id)
        case .exerciseDetail(let id): ExerciseDetailView(model: model, exerciseID: id)
        case .programme: ProgrammeView(model: model)
        case .routineEditor(let id): RoutineEditorView(model: model, routineID: id)
        case .exercises: ExercisesView(model: model)
        case .exerciseEditor(let id): ExerciseEditorView(model: model, exerciseID: id)
        case .recovery: RecoveryView(model: model)
        case .sync: SyncView(model: model)
        case .share(let id): ShareProgrammeView(model: model, routineID: id)
        case .received: ReceivedProgrammeView(model: model)
        case .progress(let trainer): ShareProgressView(model: model, trainer: trainer)
        case .progressLines(let trainer): ProgressLinesView(model: model, trainer: trainer)
        }
    }
}

/// Two columns where the pane is wide enough for them: an iPad.
enum TrainingColumns {
    /// A phone keeps its one column, on its side too.
    @MainActor static var possible: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    /// Each column is then about as wide as a phone's screen. Larger text
    /// needs more room.
    static func fit(width: CGFloat) -> Bool { width >= TrainingStyle.scaled(680) }
}

extension EnvironmentValues {
    @Entry var trainingColumns = false
    @Entry var trainingBleed: CGFloat = SessionView.barBleed
}

/// Two parts of a screen: side by side where there is room, else one
/// under the other, in the stack this is put in.
struct TColumns<Leading: View, Trailing: View>: View {
    @Environment(\.trainingColumns) private var sideBySide
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        if sideBySide {
            HStack(alignment: .top, spacing: 12) {
                column(leading)
                column(trailing)
            }
        } else {
            leading()
            trailing()
        }
    }

    private func column(_ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Takes the room it is offered without asking what is in it. A stack
/// offers a scroll view several sizes to learn how it stretches, and the
/// scroll view measures all of its content for each, though it always ends
/// up filling what is left.
struct FillLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let width = proposal.width, let height = proposal.height { return CGSize(width: width, height: height) }
        return subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A screen's content, scrolling under its header.
struct TScreen<Content: View>: View {
    /// Makes the panels below the fold once they are scrolled to: for a
    /// long screen that only shows things.
    var lazy = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        FillLayout {
            ScrollView(.vertical, showsIndicators: false) {
                if lazy {
                    LazyVStack(alignment: .leading, spacing: 12, content: content)
                        .padding(.bottom, 24)
                } else {
                    VStack(alignment: .leading, spacing: 12, content: content)
                        .padding(.bottom, 24)
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
    }
}

struct TrainingHomeView: View {
    @ObservedObject var model: TrainingModel
    @State private var pickRoutine = false
    /// A session was already running while this was in view.
    @State private var wasRunning = false

    var body: some View {
        TScreen(lazy: true) {
            TColumns {
                // A session started from here opens over this, which only
                // fades out: it is not laid out again for that.
                if let plan = model.plan, wasRunning || model.route == nil {
                    running(plan)
                } else {
                    if let session = model.continuable { justFinished(session) }
                    next
                }
                ProgressCard(model: model)
                // The newest change the assistant or the server made to a
                // routine. The others are on the Programme screen.
                let changes = model.programmeChanges
                if let change = changes.first {
                    ProgrammeChangeCard(model: model, change: change, more: changes.count - 1)
                }
            } trailing: {
                week
                records
                TPanel {
                    TRow(
                        title: "History", detail: "\(model.snapshot.finished.count) sessions", icon: TrainingIcon.history
                    ) { model.open(.history) }
                    TRule()
                    if let recovery = model.recovery, !recovery.muscles.isEmpty {
                        TRow(
                            title: "Recovery", detail: "\(recovery.muscles.filter(\.isReady).count) of \(recovery.muscles.count) muscle groups ready",
                            icon: TrainingIcon.recovery
                        ) { model.open(.recovery) }
                        TRule()
                    }
                    TRow(
                        title: "Programme", detail: "\(Programme.rotation(in: model.snapshot).count) routines in rotation",
                        icon: TrainingIcon.programme
                    ) { model.open(.programme) }
                    TRule()
                    TRow(
                        title: "Exercises", detail: "\(model.snapshot.exercises.filter { !$0.archived }.count) of your own",
                        icon: TrainingIcon.exercise
                    ) { model.open(.exercises) }
                }
            }
            if !model.syncInApp { syncLine }
        }
        .onAppear { wasRunning = model.plan != nil }
        .onChange(of: model.plan == nil) { _, none in if model.route == nil { wasRunning = !none } }
    }

    // MARK: Next session

    private var next: some View {
        TPanel(title: model.next?.why == .pin ? "Today's routine" : "Next routine", icon: TrainingIcon.session, trailing: lastDone) {
            if let upcoming = model.next {
                let routine = upcoming.routine
                let works = RoutineBody(routine, in: model.snapshot)
                let beside = TextSize.stacks
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                beside {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(routine.name).font(TrainingStyle.heading(20)).foregroundStyle(Palette.text)
                        // A routine fixed to this weekday is today's, as the
                        // server's tile says; the rotation's is only next.
                        if upcoming.why == .pin {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 6) { badges(upcoming) }
                                VStack(alignment: .leading, spacing: 4) { badges(upcoming) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Fixed to \(Schedule.dayName(Schedule.weekday(of: model.clock)))s\(upcoming.doneToday ? ", done today" : "")")
                        }
                        NextFacts(routine: routine, snapshot: model.snapshot)
                        if let works {
                            VStack(alignment: .leading, spacing: 3) {
                                HeatKey(main: true)
                                if !works.work.accessory.isEmpty { HeatKey(main: false) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    if let works { works }
                }
                TimelineView(.periodic(from: .now, by: 600)) { _ in
                    if let ready = model.recovery.flatMap({ RoutineReady(routine, $0, in: model.snapshot) }) {
                        Button { model.open(.recovery) } label: { ready.contentShape(Rectangle()) }.buttonStyle(.plain)
                            .accessibilityHint("Opens the recovery of each muscle")
                    }
                }
                // What each set will start at: the same prefill Start makes,
                // raised where every rep was got last time.
                let preview = SessionPlan.start(routine: routine, sessionID: "preview", in: model.snapshot, now: model.clock)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(preview.items.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            // Items of a superset share a bar.
                            Rectangle()
                                .fill(item.group?.isEmpty == false ? TrainingTint.rest : Color.clear)
                                .frame(width: 2, height: TrainingStyle.scaled(14))
                            Text(model.snapshot.exerciseName(item.exerciseID))
                                .font(TrainingStyle.body(13)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                            Spacer(minLength: 8)
                            Text(Self.planned(item)).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.load.opacity(0.9))
                                .lineLimit(TextSize.lines).multilineTextAlignment(TextSize.trailing)
                            if let raise = item.raised { RaisedBadge(raise: raise) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if preview.items.contains(where: { $0.raised != nil }) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "arrow.up.circle.fill").font(TrainingStyle.icon(10)).accessibilityHidden(true)
                        Text(Progression.explainer).font(TrainingStyle.mono(11)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(TrainingTint.raised)
                }
                TButton("Start", prominent: true, big: true, icon: "play.fill") { model.start(routine) }
                    .padding(.top, 4)
            } else {
                Text("No routine in the rotation yet. Build one in Programme, or just lift and add exercises as you go.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                TButton("Just lift", tint: Palette.dim, wide: true, icon: TrainingIcon.exercise) { model.start(nil) }
                    .accessibilityHint("Starts a session without a routine")
                if model.snapshot.routines.contains(where: { !$0.archived && $0.id != model.next?.routine.id }) {
                    TButton("Another routine", tint: Palette.dim, wide: true, icon: TrainingIcon.programme) { pickRoutine = true }
                }
            }
        }
        .sheet(isPresented: $pickRoutine) {
            SheetFrame(title: "Another routine", onClose: { pickRoutine = false }) {
                ScrollView {
                    VStack(spacing: 0) {
                        let routines = model.snapshot.routines.filter { !$0.archived }
                        ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                            if index > 0 { TRule() }
                            TRow(
                                title: routine.name, detail: "\(routine.items.count) exercises",
                                icon: TrainingIcon.session
                            ) {
                                pickRoutine = false
                                model.start(routine)
                            }
                        }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private func badges(_ upcoming: Programme.Next) -> some View {
        TBadge("Today", tint: TrainingTint.load, icon: TrainingIcon.pin)
        if upcoming.doneToday { TBadge("Done today", tint: TrainingTint.done, icon: TrainingIcon.done) }
    }

    /// "3 × 5 · 180": the work sets and the weight they start at.
    static func planned(_ item: PlanItem) -> String {
        let work = item.sets.filter { $0.kind != .warmup }
        guard let first = work.first ?? item.sets.first else { return "-" }
        let count = work.isEmpty ? item.sets.count : work.count
        let reps = Set(work.map(\.reps)).count <= 1 ? "\(first.reps)" : work.map { "\($0.reps)" }.joined(separator: "/")
        return first.weight > 0 ? "\(count) × \(reps) · \(Fmt.number(first.weight))" : "\(count) × \(reps)"
    }

    private var lastDone: String? {
        guard let last = model.snapshot.finished.first else { return nil }
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: last.started), to: Calendar.current.startOfDay(for: model.clock)
        ).day ?? 0
        switch days {
        case 0: return "last: today"
        case 1: return "last: yesterday"
        default: return "last: \(days) days ago"
        }
    }

    private func running(_ plan: SessionPlan) -> some View {
        TPanel(
            title: "Session running", icon: TrainingIcon.session, trailing: "\(plan.loggedCount) of \(plan.plannedCount) sets",
            tint: TrainingTint.done
        ) {
            Text(plan.routineName).font(TrainingStyle.heading(20)).foregroundStyle(Palette.text)
            HStack(spacing: 6) {
                Image(systemName: TrainingIcon.time).font(TrainingStyle.icon(10)).foregroundStyle(Palette.dim)
                    .accessibilityHidden(true)
                TLabel("Elapsed")
                Text(plan.startedAt, style: .timer).font(TrainingStyle.mono(13)).foregroundStyle(Palette.text)
            }
            TBar(fraction: plan.progress, tint: TrainingTint.done)
            TButton("Resume", tint: TrainingTint.done, prominent: true, big: true, icon: "play.fill") { model.start(nil) }
        }
    }

    /// The way back into the session that ended last: finished too soon,
    /// or there is time for more after all.
    private func justFinished(_ session: SessionRecord) -> some View {
        let sets = model.snapshot.sets(in: session.id).count
        return TPanel(
            title: "Last session", icon: TrainingIcon.done, trailing: session.ended.map { Fmt.time($0) },
            tint: TrainingTint.done
        ) {
            TRow(
                title: model.snapshot.routine(session.routineID)?.name ?? "Open session",
                detail: "\(sets) \(sets == 1 ? "set" : "sets") logged", icon: TrainingIcon.session
            ) { model.open(.sessionDetail(sessionID: session.id)) }
            ContinueButton(model: model, sessionID: session.id)
        }
    }

    // MARK: Week

    private var week: some View {
        let days = TrainingCalendar.days(weeks: 1, now: model.clock, in: model.snapshot)
        let count = days.reduce(0) { $0 + $1.sessionIDs.count }
        let volume = days.reduce(0) { $0 + $1.volumeKg }
        return TPanel(
            title: "This week", icon: TrainingIcon.history,
            trailing: count == 0 ? "no sessions yet" : "\(count) \(count == 1 ? "session" : "sessions"), \(Fmt.volume(volume, in: model.settings.units))"
        ) {
            HStack(spacing: 6) {
                ForEach(days) { day in DayCell(day: day, tall: true) { open(day) } }
            }
        }
    }

    private func open(_ day: TrainingDay) {
        if let id = day.sessionIDs.last { model.open(.sessionDetail(sessionID: id)) }
    }

    // MARK: Records

    private var records: some View {
        let since = model.clock.addingTimeInterval(-30 * 86400)
        let recent = Records.recent(in: model.snapshot, since: since, limit: 5)
        return TPanel(title: "Recent PRs", icon: TrainingIcon.record, trailing: "30 days", tint: TrainingTint.record) {
            if recent.isEmpty {
                Text("None in the last 30 days.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.offset) { index, pr in
                        if index > 0 { TRule() }
                        PRRow(pr: pr, name: model.snapshot.exerciseName(pr.exerciseID)) {
                            model.open(.exerciseDetail(exerciseID: pr.exerciseID))
                        }
                    }
                }
            }
        }
    }

    // MARK: Sync

    /// Where the sync stands, in a line. It says only what is so: what is
    /// waiting, what was refused, when the server last answered.
    private var syncLine: some View {
        let line = SyncLine(model: model)
        return Button {
            if model.canSync { model.open(.sync) }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(line.tint).frame(width: 6, height: 6)
                Text(line.text).font(TrainingStyle.mono(11)).foregroundStyle(line.tint == Palette.dim ? Palette.faint : line.tint)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canSync {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: TrainingStyle.scaled(10), weight: .semibold)).foregroundStyle(Palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 4)
            .frame(minHeight: model.canSync ? TrainingStyle.minTarget : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(model.canSync ? "Opens sync" : "")
    }
}

/// One record that was beaten: the exercise, the figure, when.
struct PRRow: View {
    let pr: PR
    let name: String
    var showName = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                // A shape as well as a colour: a record is a trophy.
                TIconTile(symbol: TrainingIcon.record, tint: TrainingTint.record)
                VStack(alignment: .leading, spacing: 3) {
                    if showName {
                        Text(name).font(TrainingStyle.body(13)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                    }
                    TLabel(pr.kind.label, size: 9)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(pr.text).font(TrainingStyle.mono(13)).foregroundStyle(TrainingTint.record).lineLimit(1).fixedSize()
                    Text(Fmt.day(pr.at)).font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                }
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Record, \(showName ? "\(name), " : "")\(pr.kind.label), \(pr.text), \(Fmt.day(pr.at))")
    }
}

/// Under the next routine's name: how much there is to do, about how long
/// it takes, and when it was last done.
struct NextFacts: View {
    let routine: Routine
    let snapshot: TrainingSnapshot

    var body: some View {
        let count = routine.items.count
        let exercises = "\(count) \(count == 1 ? "exercise" : "exercises")"
        // The minutes are an estimate from the sets and the rest targets
        // (`Programme.estimatedSeconds`), not a record of past sessions.
        let about = Programme.about(Programme.estimatedSeconds(routine, in: snapshot))
        let last = Programme.lastDone(routineID: routine.id, in: snapshot)
        VStack(alignment: .leading, spacing: 4) {
            if count > 0 {
                // Beside the body drawing a phone has no room for one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { figures(exercises, about) }
                    VStack(alignment: .leading, spacing: 4) { figures(exercises, about) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(exercises), \(about)")
            }
            let day = last.map { Fmt.day($0) }
            ViewThatFits(in: .horizontal) {
                lastDone(day.map { "Last done \($0)" } ?? "Not done yet")
                lastDone(day.map { "Last \($0)" } ?? "Not done yet")
            }
        }
    }

    private func lastDone(_ text: String) -> some View {
        TFigure(symbol: TrainingIcon.history, text: text, tint: Palette.dim, size: 11)
    }

    @ViewBuilder private func figures(_ exercises: String, _ about: String) -> some View {
        TFigure(symbol: TrainingIcon.exercise, text: exercises, tint: TrainingTint.load)
        TFigure(symbol: TrainingIcon.time, text: about, tint: Palette.text)
    }
}

/// A day of the week strip or the calendar: lit when there was a session.
struct DayCell: View {
    let day: TrainingDay
    var tall = false
    let action: () -> Void

    private static let letters = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        let trained = !day.sessionIDs.isEmpty
        let calendar = Calendar.current
        Button(action: action) {
            VStack(spacing: 4) {
                if tall {
                    TLabel(Self.letters[calendar.component(.weekday, from: day.date) - 1], color: day.isToday ? Palette.accent : Palette.faint, size: 9)
                }
                Text("\(calendar.component(.day, from: day.date))")
                    .font(TrainingStyle.mono(12))
                    .foregroundStyle(trained ? Palette.void : (day.isFuture ? Palette.ghost : Palette.dim))
                    .frame(maxWidth: .infinity, minHeight: tall ? 34 : 30)
                    .background(Chamfer(cut: 5).fill(trained ? Palette.accent : Color.clear))
                    .overlay(Chamfer(cut: 5).strokeBorder(day.isToday ? Palette.accent : Palette.line.opacity(trained ? 0 : 0.7), lineWidth: 1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!trained)
        .accessibilityLabel("\(Fmt.day(day.date))\(trained ? ", session" : "")\(day.isToday ? ", today" : "")")
    }
}
