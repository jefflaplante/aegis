import AegisCore
import AegisDesign
import AegisFood
import AegisScene
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// Settings, Backup: one file out, one file in, and what neither does.
struct BackupPanel: View {
    @ObservedObject var home: HealthHome
    @State private var making = false
    @State private var made: ExportedFile?
    @State private var restoring = false
    @State private var problem: String?
    @State private var last = BackupReminder().made

    var body: some View {
        HUDPanel(title: "Backup", trailing: last.map { "last \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "none yet") {
            note("Your data is only on this iPhone. It is not in your iCloud backup, so if the iPhone is lost or reset, it is gone unless you have saved a file.")
            note("The file holds your training, food and health records and is not encrypted: anyone who has it can read it. Keep it somewhere private.")
            if home.sample {
                note("This is the sample data. Switch to your own data to save or restore a file.")
            } else {
                HUDButton(title: making ? "Making the file" : "Save a backup file", symbol: "square.and.arrow.up", enabled: !making) {
                    Task { await make() }
                }
                HUDButton(title: "Restore from a file", symbol: "arrow.counterclockwise", tint: Theme.dim) { restoring = true }
            }
            if let problem {
                Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
        #if os(iOS)
        .sheet(item: $made) { file in
            ShareSheet(url: file.url) { saved in
                try? FileManager.default.removeItem(at: file.url)
                if saved {
                    BackupReminder().saved()
                    last = BackupReminder().made
                    home.checkBackup()
                }
                made = nil
            }
        }
        #endif
        .sheet(isPresented: $restoring) {
            RestoreSheet(backup: home.backup, now: { try? await home.recordCounts() }) {
                restoring = false
                home.restartToRestore()
            } onClose: { restoring = false }
        }
    }

    private func make() async {
        making = true
        defer { making = false }
        problem = nil
        do {
            made = ExportedFile(url: try await home.makeBackup())
        } catch {
            problem = "The file could not be made, and your data is as it was: \(HealthBackup.failure(error).message)"
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// Choose a file, see what is in it beside what is here, then decide.
struct RestoreSheet: View {
    let backup: HealthBackup
    /// What the app holds now; nil before it holds anything.
    let now: () async -> RecordCounts?
    /// The file's set is to replace what is here.
    let onRestore: () -> Void
    let onClose: () -> Void

    @State private var choosing = false
    @State private var trying = false
    @State private var tried: HealthBackup.Tried?
    @State private var current: RecordCounts?
    @State private var problem: String?

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Restore from a file", color: Theme.text, size: 13)
                        Spacer()
                        HUDButton(title: "Cancel", tint: Theme.dim, action: onClose)
                    }
                    if let tried { decision(tried) } else { choice }
                }
                .padding(18)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(trying)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            Task { await attempt(url) }
        }
    }

    private var choice: some View {
        HUDPanel(title: "Backup file") {
            text("Choose a file that \(HostApp.name) saved. It is checked first, and nothing changes until you confirm.")
            HUDButton(title: trying ? "Checking the file" : "Choose a file", symbol: "folder", prominent: true, enabled: !trying) {
                choosing = true
            }
            if let problem {
                Text("\(problem) Nothing was changed.").font(Theme.body(12)).foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func decision(_ tried: HealthBackup.Tried) -> some View {
        HUDPanel(title: "Backup file", trailing: tried.made.formatted(date: .abbreviated, time: .shortened)) {
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 7) {
                if current != nil {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        HUDLabel(text: "Here now", color: Theme.dim, size: 9)
                        HUDLabel(text: "In the file", color: Theme.accent, size: 9)
                    }
                }
                ForEach(Array(tried.counts.lines.enumerated()), id: \.offset) { n, line in
                    GridRow {
                        Text(line.label).font(Theme.body(13)).foregroundStyle(Theme.dim).gridColumnAlignment(.leading)
                        if let current { Text("\(current.lines[n].count)").font(Theme.mono(13)).foregroundStyle(Theme.dim) }
                        Text("\(line.count)").font(Theme.mono(13)).foregroundStyle(Theme.text)
                    }
                }
            }
        }
        HUDPanel(title: "What happens", tint: Theme.warn) {
            text(current == nil
                ? "The file becomes your data on this iPhone."
                : "Everything in the app now is replaced by what is in the file. The two are not put together: what you logged since the file was made is lost.")
            text("Reading Apple Health is off after a restore. Switch it on again in Settings.")
            HUDButton(title: current == nil ? "Use this file" : "Replace my data", symbol: "arrow.counterclockwise",
                      tint: current == nil ? Theme.accent : Theme.warn, prominent: true) {
                do {
                    try backup.folders.commit()
                    onRestore()
                } catch {
                    self.tried = nil
                    problem = HealthBackup.failure(error).message
                }
            }
        }
    }

    private func attempt(_ url: URL) async {
        trying = true
        defer { trying = false }
        problem = nil
        do {
            let copy = try await Self.copy(url)
            defer { try? FileManager.default.removeItem(at: copy) }
            let found = try await backup.examine(copy)
            current = await now()
            tried = found
        } catch {
            problem = HealthBackup.failure(error).message
        }
    }

    /// The file as it is now, brought here from wherever Files has it.
    private static func copy(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)")
                var refused: NSError?
                var result: Result<URL, Error> = .failure(CocoaError(.fileReadUnknown))
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &refused) { real in
                    result = Result { try FileManager.default.copyItem(at: real, to: copy); return copy }
                }
                done.resume(with: refused.map { .failure($0) } ?? result)
            }
        }
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// After a restore is confirmed: the stores are open on the old set until
/// the app starts again, so nothing more can be logged.
struct RestartCover: View {
    var body: some View {
        ZStack {
            Backdrop()
            HUDPanel(title: "Ready to restore") {
                Text("Close \(HostApp.name) in the app switcher and open it again. It then opens with the data from the file.")
                    .font(Theme.body(14)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your data from before is kept until that has worked.")
                    .font(Theme.body(12)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
    }
}

/// One line above the page when there has been no backup for a while.
struct BackupLine: View {
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("No backup file in the last month.").font(Theme.body(12)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            HUDButton(title: "Later", tint: Theme.dim, action: onLater)
            HUDButton(title: "Save one", action: onOpen)
        }
    }
}

#if os(iOS)
/// The system's share sheet, which also says whether the file went anywhere.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { how, completed, _, _ in done(completed && how != .copyToPasteboard) }
        sheet.excludedActivityTypes = [.copyToPasteboard]
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
