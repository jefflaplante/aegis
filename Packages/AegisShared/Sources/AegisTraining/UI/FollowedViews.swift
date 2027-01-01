import AegisCore
import AegisDesign
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The client's screens: a trainer's programme as it arrives, and sending
/// back how it goes.

func words(_ text: String, tint: Color = Palette.dim) -> some View {
    Text(text).font(TrainingStyle.body(13)).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
}

/// What a trainer sent, under "From your trainer": all of it, what sharing
/// means, and, for a new version, what changes.
struct TrainerProgrammeView: View {
    @ObservedObject var model: TrainingModel
    let programme: SharedProgramme
    let arrival: TrainerArrival

    @State private var placement: ProgrammeArrival.Placement = .after
    /// Of the days changed on both sides: true is the trainer's.
    @State private var taken: [String: Bool] = [:]

    private var shares: Bool { programme.trainer.flatMap { model.trainer($0.key) }?.shares ?? false }

    var body: some View {
        let hasRotation = !Programme.rotation(in: model.snapshot).isEmpty
        let place = hasRotation ? placement : .instead
        let fits = arrival.fits(place, in: model.snapshot)
        let asked = arrival.crossed.contains { taken[$0.id] == nil }

        TPanel(title: "Programme", icon: TrainingIcon.programme, trailing: "version \(programme.trainer?.version ?? 1)") {
            Text(verbatim: programme.name).font(TrainingStyle.heading(20)).foregroundStyle(Palette.text)
            if let length { words(length) }
            words(opening)
        }
        ForEach(arrival.days) { day in TrainerDayPanel(day: day, model: model, movements: arrival.movements, taken: $taken[day.id]) }
        if case .here = arrival.standing {
            TButton("Close", prominent: true, big: true) { model.closeReceived() }
        } else {
            if arrival.standing == .new, hasRotation {
                TPanel(title: "Your rotation", icon: TrainingIcon.rotation) {
                    TSegments(options: [(.after, "Add to it"), (.instead, "Replace it"), (.aside, "Leave it")], selection: $placement)
                    words("Your own routines stay as they are. \(explain)")
                }
            }
            if !shares { sharing }
            if !fits {
                TFigure(symbol: TrainingIcon.caution, text: "A rotation holds \(ProgrammeArrival.longestRotation) routines at most.", tint: TrainingTint.caution)
            }
            let theirs = Set(taken.filter(\.value).keys)
            TButton(
                asked ? "Choose for each day you changed" : arrival.standing == .new ? "Add programme" : "Use this version",
                prominent: true, big: true, icon: TrainingIcon.done
            ) { model.addFromTrainer(theirs: theirs, shares: true, placement: place) }
                .disabled(asked || !fits)
            if !shares {
                TButton(arrival.standing == .new ? "Add without sharing" : "Use it without sharing", tint: Palette.dim, wide: true) {
                    model.addFromTrainer(theirs: theirs, shares: false, placement: place)
                }
                .disabled(asked || !fits)
            }
            TButton("Not now", tint: Palette.dim, wide: true) { model.closeReceived() }
        }
    }

    private var length: String? {
        let week = programme.trainer?.perWeek.map { "\($0) \($0 == 1 ? "day" : "days") a week" }
        let weeks = programme.trainer?.weeks.map { "\($0) \($0 == 1 ? "week" : "weeks")" }
        let parts = [week, weeks].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var opening: String {
        let demo = model.isDemo ? " This is the demo: what you add here is not kept." : ""
        switch arrival.standing {
        case .new: return "From your trainer. Nothing is added until you say so.\(demo)"
        case .update(let from): return "You have version \(from). This one changes the same routines, so what you lifted stays with them.\(demo)"
        case .here(let version):
            return version == programme.trainer?.version ? "You have this version already." : "You have a later version, \(version), already."
        }
    }

    private var explain: String {
        switch placement {
        case .after: return "These come after them."
        case .instead: return "These become your rotation, and your own are kept under Not in the rotation."
        case .aside: return "These are kept under Not in the rotation."
        }
    }

    private var sharing: some View {
        TPanel(title: "Sharing progress", icon: "lock", tint: TrainingTint.client) {
            words("This programme comes with a code, so that your trainer can tell your progress files from other people's.", tint: Palette.text)
            words("Nothing is sent by itself. You send a file when you want to, and see what is in it first.", tint: Palette.text)
            words("Your trainer may ask an AI assistant about your training. It is not given your name.", tint: Palette.text)
            words("Your name is not in the file. Your trainer will see who sent the message.", tint: TrainingTint.caution)
        }
    }
}

private struct TrainerDayPanel: View {
    let day: TrainerArrival.Day
    @ObservedObject var model: TrainingModel
    let movements: [String: ProgrammeArrival.Movement]
    @Binding var taken: Bool?

    var body: some View {
        TPanel {
            HStack(spacing: 8) {
                Text(verbatim: day.routine.name).font(TrainingStyle.heading(16)).foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                if let badge { TBadge(badge.0, tint: badge.1) }
            }
            switch day.change {
            case .added, .same: items(day.routine)
            case .changed(let lines): bullets(lines)
            case .crossed(let mine, let theirs):
                words("You changed this one yourself, and so did your trainer. Choose which to keep.", tint: TrainingTint.caution)
                TLabel("Yours")
                bullets(mine)
                TLabel("Your trainer's")
                bullets(theirs)
                TSegments(options: [(false, "Keep mine"), (true, "Use theirs")] as [(value: Bool?, label: String)], selection: $taken)
            case .dropped: words("Your trainer took it out. It leaves your rotation, and its sessions stay in History.")
            }
            if !day.routine.note.isEmpty, day.change != .dropped {
                Text(verbatim: day.routine.note).font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var badge: (String, Color)? {
        switch day.change {
        case .added: return ("New", TrainingTint.load)
        case .same: return nil
        case .changed: return ("Changed", TrainingTint.load)
        case .crossed: return ("Both changed it", TrainingTint.caution)
        case .dropped: return ("Taken out", Palette.dim)
        }
    }

    private func bullets(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line).font(TrainingStyle.body(13)).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func items(_ routine: Routine) -> some View {
        let names = Dictionary(movements.values.map { ($0.exercise.id, $0.exercise.name) }, uniquingKeysWith: { a, _ in a })
        return ForEach(Array(routine.items.enumerated()), id: \.offset) { _, item in
            HStack(spacing: 8) {
                Text(verbatim: names[item.exerciseID] ?? "").font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                    .lineLimit(TextSize.lines)
                Spacer(minLength: 8)
                Text(item.summary).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.load.opacity(0.9)).lineLimit(TextSize.lines)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// On the home screen and a session's summary: sessions of a trainer's
/// programme that were not sent yet.
struct ProgressCard: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        ForEach(model.trainers.filter { $0.shares && model.unshared($0) > 0 }) { link in
            let count = model.unshared(link)
            TPanel(title: "Your trainer", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
                words("\(count) \(count == 1 ? "session" : "sessions") of \(link.programmes.last?.name ?? "the programme") not sent yet.", tint: Palette.text)
                TButton("Share progress", tint: TrainingTint.client, wide: true, icon: TrainingIcon.share) {
                    model.open(.progress(trainer: link.trainer))
                }
            }
        }
    }
}

/// Exactly what a progress file says, and the button that sends it.
struct ShareProgressView: View {
    @ObservedObject var model: TrainingModel
    let trainer: Data

    @State private var failed = false
    @State private var sending = false
    @State private var refused = false

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Share progress", onBack: model.back)
            TScreen {
                if let link = model.trainer(trainer) {
                    if link.shares { content(link) } else { off(link) }
                }
            }
        }
        .task(id: key) { make() }
    }

    private var made: ProgressMade? { model.progressMade?.trainer == trainer ? model.progressMade : nil }

    /// What a new file is made for.
    private var key: [String] {
        let link = model.trainer(trainer)
        return ["\(link?.heart ?? false)", "\(link?.shares ?? false)", "\(model.snapshot.sessions.count)", "\(model.snapshot.sets.count)"]
    }

    private func make() {
        model.progressFile(trainer)
        let link = model.trainer(trainer)
        failed = made == nil && link?.shares == true && !(link?.report(model.snapshot, now: model.clock).sessions.isEmpty ?? true)
    }

    @ViewBuilder private func off(_ link: TrainerLink) -> some View {
        TPanel(title: link.programmes.last?.name ?? "Programme", icon: "lock", tint: TrainingTint.client) {
            words("You added this programme without sharing. Turned on, you can send your trainer a file of how it goes. Nothing is sent by itself.", tint: Palette.text)
            words("Your trainer may ask an AI assistant about your training. It is not given your name.", tint: Palette.text)
            TButton("Turn on sharing", prominent: true, wide: true) {
                var link = link
                link.startSharing()
                model.save(link)
            }
        }
    }

    @ViewBuilder private func content(_ link: TrainerLink) -> some View {
        let new = model.unshared(link)
        TPanel(title: link.programmes.last?.name ?? "Programme", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
            Text(new == 0 ? "Nothing new" : "\(new) new \(new == 1 ? "session" : "sessions")")
                .font(TrainingStyle.heading(20)).foregroundStyle(Palette.text)
            words(covers(link))
        }
        TColumns {
            list("In the file", icon: "doc", tint: TrainingTint.done, mark: TrainingIcon.done, [
                "Lifts, weights, reps and effort", "The day and length of each session", "Your code, \(link.client?.code ?? "")",
            ] + (link.heart ? ["Average and top heart rate"] : []))
        } trailing: {
            list("Never in the file", icon: "lock", tint: Palette.dim, mark: "xmark", [
                "Your name, your notes or the \(HostApp.device)'s name", "Times of day, time zone or place",
                "Body weight, or training outside this programme", "Names of exercises you made",
            ])
        }
        TPanel {
            TSwitch(title: "Add heart rate", isOn: Binding(get: { link.heart }, set: { on in
                var link = link
                link.heart = on
                model.save(link)
            }))
            if link.programmes.contains(where: { $0.asksHeart == true }) { words("Your trainer asked for it. It is up to you.") }
            if model.reminder != nil {
                TRule()
                TSwitch(title: "Remind me on Sundays", isOn: Binding(get: { link.reminds }, set: remind))
                words(refused ? "Notifications are off for this app. Turn them on in the \(HostApp.device)'s Settings." : "Only if there is something new.",
                      tint: refused ? TrainingTint.caution : Palette.dim)
            }
        }
        TFigure(symbol: TrainingIcon.caution, text: "Messages and Mail show your trainer who sent it.", tint: TrainingTint.caution)
        words("Only your trainer can open the file.")
        if failed { words("The file could not be made. Free some space and try again.", tint: TrainingTint.caution) }
        send
        TButton("See every line", tint: Palette.dim, wide: true, icon: "list.bullet") { model.open(.progressLines(trainer: trainer)) }
            .disabled(made == nil)
    }

    @ViewBuilder private var send: some View {
        TButton("Send", prominent: true, big: true, icon: TrainingIcon.share) { sending = true }
            .disabled(made == nil)
            .accessibilityHint("Opens the share sheet, with Messages and Mail in it")
            .shares(made?.url, isPresented: $sending) { sent in if sent { model.progressSent(trainer) } }
    }

    private func covers(_ link: TrainerLink) -> String {
        guard let report = made?.report, let first = report.sessions.first?.day, let last = report.sessions.last?.day else {
            return "There is no finished session of this programme yet."
        }
        let count = report.sessions.count
        let days = ProgressLinesView.day(first) + (first == last ? "" : " to \(ProgressLinesView.day(last))")
        return "The file covers \(days), \(count) \(count == 1 ? "session" : "sessions")."
    }

    private func remind(_ on: Bool) {
        guard var link = model.trainer(trainer) else { return }
        link.reminds = on
        model.save(link)
        model.remindOfProgress()
        guard on else { return refused = false }
        Task {
            refused = await model.reminder?.allowed() == false
            if refused, var link = model.trainer(trainer) {
                link.reminds = false
                model.save(link)
            }
            model.remindOfProgress()
        }
    }

    private func list(_ title: String, icon: String, tint: Color, mark: String, _ lines: [String]) -> some View {
        TPanel(title: title, icon: icon, tint: tint) {
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: mark).font(TrainingStyle.icon(11)).foregroundStyle(tint).accessibilityHidden(true)
                    words(line, tint: tint == Palette.dim ? Palette.dim : Palette.text)
                }
            }
        }
    }
}

/// The file, line by line: what the report says and nothing that it does
/// not.
struct ProgressLinesView: View {
    @ObservedObject var model: TrainingModel
    let trainer: Data

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Every line", onBack: model.back)
            if let link = model.trainer(trainer), let made = model.progressMade, made.trainer == trainer {
                let report = made.report
                TScreen(lazy: true) {
                    TPanel(title: "File", icon: "doc") {
                        words("Code \(link.client?.code ?? ""). Made \(Self.day(report.made)), number \(report.number).", tint: Palette.text)
                        ForEach(Array(report.programmes.enumerated()), id: \.offset) { _, programme in
                            words("\(link.programmes.first { $0.id == programme.id }?.name ?? "Programme"), version \(programme.version)", tint: Palette.text)
                        }
                    }
                    ForEach(report.sessions.reversed(), id: \.id) { session in panel(session, report, link) }
                }
            }
        }
    }

    private func panel(_ session: ProgressReport.Session, _ report: ProgressReport, _ link: TrainerLink) -> some View {
        let followed = link.programmes.indices.contains(session.programme) ? link.programmes[session.programme] : nil
        return TPanel(
            title: followed?.days.last { $0.theirs == session.routine }?.name ?? "Routine", icon: TrainingIcon.session,
            trailing: "\(Self.day(session.day)), \(session.minutes) min"
        ) {
            if let average = session.hrAvg { words("Heart rate \(average) average\(session.hrMax.map { ", \($0) top" } ?? "")") }
            ForEach(Array(session.sets.enumerated()), id: \.offset) { _, set in
                HStack(spacing: 8) {
                    Text(verbatim: name(report.exercises[set.exercise], followed)).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                        .lineLimit(TextSize.lines)
                    Spacer(minLength: 8)
                    Text(Self.line(set)).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.load)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func name(_ movement: ProgressReport.Movement, _ followed: TrainerLink.Followed?) -> String {
        if let name = movement.name { return name }
        guard let id = movement.id, let mine = followed?.exercises.first(where: { $0.value == id })?.key else { return "Other exercise" }
        return model.snapshot.exerciseName(mine)
    }

    static func line(_ set: ProgressReport.Set) -> String {
        var out = set.kind == .work ? "" : "\(set.kind.label.lowercased()) "
        if let weight = set.weight, weight > 0, let unit = set.unit { out += "\(Fmt.weight(weight, unit)) x " }
        out += set.seconds.map { "\($0) s" } ?? "\(set.reps ?? 0)"
        if let rpe = set.rpe { out += ", RPE \(Fmt.number(rpe))" }
        return out
    }

    /// "Mon 2 Mar".
    static func day(_ text: String) -> String {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
        else { return text }
        return Fmt.day(date)
    }
}

#if os(iOS)
/// The system's share sheet, which says whether anything was sent.
struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#elseif os(macOS)
/// The system's share menu, at the button that opened it. It says whether
/// a way to send was chosen, which is as much as a Mac tells.
private struct ShareMenu: NSViewRepresentable {
    let url: URL?
    let isPresented: Bool
    let done: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.done = done
        guard isPresented, let url, context.coordinator.picker == nil else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = context.coordinator
        context.coordinator.picker = picker
        // Once the button's own press is over.
        DispatchQueue.main.async { picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY) }
    }

    @MainActor final class Coordinator: NSObject, NSSharingServicePickerDelegate {
        var picker: NSSharingServicePicker?
        var done: (Bool) -> Void = { _ in }

        nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            let chosen = service != nil
            // AppKit says so on the main thread.
            MainActor.assumeIsolated {
                self.picker = nil
                done(chosen)
            }
        }
    }
}
#endif

extension View {
    /// Offers a file to Messages, Mail and the rest while `isPresented`.
    /// `done` is told whether it went anywhere.
    func shares(_ url: URL?, isPresented: Binding<Bool>, done: @escaping (Bool) -> Void) -> some View {
        #if os(iOS)
        sheet(isPresented: isPresented) {
            if let url {
                ActivitySheet(url: url) { sent in
                    isPresented.wrappedValue = false
                    done(sent)
                }
                .presentationDetents([.medium, .large])
            }
        }
        #elseif os(macOS)
        background(ShareMenu(url: url, isPresented: isPresented.wrappedValue) { sent in
            isPresented.wrappedValue = false
            done(sent)
        })
        #else
        self
        #endif
    }
}
