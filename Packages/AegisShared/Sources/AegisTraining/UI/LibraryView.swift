import AegisDesign
import SwiftUI

/// Training where no session is run (the Mac): the programme and the
/// exercises at once, to put together and keep in order.
struct TrainingLibraryView: View {
    @ObservedObject var model: TrainingModel
    @Environment(\.trainingColumns) private var sideBySide
    @State private var query = ""

    var body: some View {
        if sideBySide {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    programmeHeader
                    TScreen { programme }
                }
                VStack(spacing: 8) {
                    exercisesHeader
                    search
                    TScreen { ExerciseListPanels(model: model, query: query) }
                }
            }
        } else {
            TScreen {
                programmeHeader
                programme
                exercisesHeader
                search
                ExerciseListPanels(model: model, query: query)
            }
        }
    }

    private var programmeHeader: some View {
        LibraryHeader(title: "Programme") { ShareProgrammeButton(model: model) }
    }

    private var exercisesHeader: some View {
        LibraryHeader(title: "Exercises") {
            TButton("New", icon: "plus") { model.open(.exerciseEditor(exerciseID: nil)) }
        }
    }

    private var search: some View {
        TField(label: "", placeholder: "Search exercises", text: $query)
    }

    @ViewBuilder private var programme: some View {
        ProgrammePanels(model: model)
        TPanel {
            TRow(
                title: "History", detail: "\(model.snapshot.finished.count) sessions", icon: TrainingIcon.history
            ) { model.open(.history) }
            if let recovery = model.recovery, !recovery.muscles.isEmpty {
                TRule()
                TRow(
                    title: "Recovery", detail: "\(recovery.muscles.filter(\.isReady).count) of \(recovery.muscles.count) muscle groups ready",
                    icon: TrainingIcon.recovery
                ) { model.open(.recovery) }
            }
        }
        if !model.syncInApp { SyncLineButton(model: model) }
    }
}

private struct LibraryHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            TLabel(title, color: Palette.text, size: 12).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: TrainingStyle.scaled(34))
    }
}
