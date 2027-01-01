import AegisCore
import AegisDesign
import AegisFood
import AegisScene
import AegisTraining
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// Settings, Backup: one file out, one file in, and what neither does.
struct BackupPanel: View {
    @ObservedObject var home: HealthHome
    @AppStorage(TrainerTools.key) private var trains = false
    @State private var making = false
    @State private var made: ExportedFile?
    @State private var restoring = false
    /// Setting the passphrase: for the first file, or to change it.
    @State private var setting: PassphraseSheet.Purpose?
    /// The passphrase was set to save a file, which is made once its sheet
    /// has gone.
    @State private var saveNext = false
    @State private var problem: String?
    @State private var last = BackupReminder().made
    @State private var passphraseSet = BackupKeys().passphraseSet

    var body: some View {
        HUDPanel(title: "Backup", trailing: last.map { "last \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "none yet") {
            note("Your data is only on this \(HostApp.device). It is not in your iCloud backup, so if the \(HostApp.device) is lost or reset, it is gone unless you have saved a file.")
            note("The file holds your training, food and health records\(trains ? ", your clients and your programs" : ""), and is encrypted. This \(HostApp.device) opens its own files by itself. Any other device needs your backup passphrase.")
            if home.sample {
                note("This is the sample data. Switch to your own data to save or restore a file.")
            } else {
                HUDButton(title: making ? "Making the file" : "Save a backup file", symbol: "square.and.arrow.up", enabled: !making) {
                    if passphraseSet == nil { setting = .first } else { Task { await make() } }
                }
                HUDButton(title: "Restore from a file", symbol: "arrow.counterclockwise", tint: Theme.dim) { restoring = true }
                if let passphraseSet {
                    note("Passphrase set \(passphraseSet.formatted(date: .abbreviated, time: .omitted)). Nobody can recover it if you lose it.")
                    HUDButton(title: "Change the passphrase", symbol: "key", tint: Theme.dim) { setting = .change }
                }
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
        .sheet(item: $setting, onDismiss: {
            guard saveNext else { return }
            saveNext = false
            Task { await make() }
        }) { purpose in
            PassphraseSheet(purpose: purpose, keys: home.backup.keys) {
                passphraseSet = BackupKeys().passphraseSet
                problem = nil
                saveNext = purpose == .first
                setting = nil
            } onClose: { setting = nil }
        }
    }

    private func make() async {
        making = true
        defer { making = false }
        problem = nil
        do {
            made = ExportedFile(url: try await home.makeBackup())
        } catch BackupFile.Failure.noPassphraseSet {
            passphraseSet = nil
            setting = .first
        } catch {
            problem = "The file could not be made, and your data is as it was: \(HealthBackup.failure(error).message)"
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// The passphrase that opens the owner's files on another device: typed
/// twice here, and after that only to restore there.
struct PassphraseSheet: View {
    enum Purpose: String, Identifiable {
        case first, change
        var id: String { rawValue }
    }

    let purpose: Purpose
    let keys: BackupKeys
    let onSet: () -> Void
    let onClose: () -> Void

    @State private var first = ""
    @State private var again = ""
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: purpose == .first ? "Backup passphrase" : "Change the passphrase", color: Theme.text, size: 13)
                        Spacer()
                        HUDButton(title: "Cancel", tint: Theme.dim, action: onClose)
                    }
                    HUDPanel(title: "What it is for") {
                        text("Your backup files are encrypted. This \(HostApp.device) opens the ones it made without asking. To restore one on another device, or here after the \(HostApp.device) was erased or the app deleted, you type this passphrase.")
                        if purpose == .change {
                            text("It is for the files you save from now on. Files you saved before still need the passphrase they were saved with.")
                        }
                        Text("It is not kept anywhere, and nobody can recover it. Write it down in your password manager.")
                            .font(Theme.body(13)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    HUDPanel(title: purpose == .first ? "Choose one" : "New passphrase") {
                        HUDField(label: "Passphrase", placeholder: "four or more unrelated words", text: $first, secure: true, autofocus: true)
                        HUDField(label: "The same again", text: $again, secure: true, onSubmit: set)
                        if let problem {
                            Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                        }
                        HUDButton(
                            title: working ? "Setting it" : purpose == .first ? "Set it and save a file" : "Set it", symbol: "checkmark",
                            prominent: !first.isEmpty && !again.isEmpty, enabled: !working && !first.isEmpty && !again.isEmpty, action: set)
                    }
                }
                .padding(18)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(working)
    }

    private func set() {
        problem = RecoveryLock.problem(first, again: again)
        guard problem == nil, !working else { return }
        working = true
        let keys = keys, passphrase = first
        Task {
            do {
                try await HealthBackup.offMain { try keys.setPassphrase(passphrase) }
                onSet()
            } catch {
                problem = HealthBackup.failure(error).message
            }
            working = false
        }
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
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
    /// The chosen file, brought here, while it waits for its passphrase.
    @State private var locked: URL?
    @State private var passphrase = ""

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
                    if let tried { decision(tried) } else if locked != nil { unlock } else { choice }
                }
                .padding(18)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(trying)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            Task { await bring(url) }
        }
        .onDisappear { forget() }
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

    private var unlock: some View {
        HUDPanel(title: "Passphrase") {
            text("This file was saved on another device, or before this app was installed here. Type the backup passphrase it was saved with.")
            HUDField(label: "Backup passphrase", text: $passphrase, secure: true, autofocus: true, onSubmit: tryPassphrase)
            if let problem {
                Text("\(problem) Nothing was changed.").font(Theme.body(12)).foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HUDButton(title: trying ? "Opening the file" : "Open the file", symbol: "key", prominent: !passphrase.isEmpty,
                      enabled: !trying && !passphrase.isEmpty, action: tryPassphrase)
            HUDButton(title: "Choose another file", symbol: "folder", tint: Theme.dim, enabled: !trying) {
                forget()
                problem = nil
                choosing = true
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
                ForEach(Array(tried.counts.lines.enumerated()).filter { tried.counts.says($0.offset) || current?.says($0.offset) == true }, id: \.offset) { n, line in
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
                ? "The file becomes your data on this \(HostApp.device)."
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

    private func bring(_ url: URL) async {
        guard !trying else { return }
        trying = true
        forget()
        problem = nil
        do {
            await attempt(try await Self.copy(url), passphrase: nil)
        } catch {
            problem = HealthBackup.failure(error).message
        }
        trying = false
    }

    private func tryPassphrase() {
        guard let locked, !trying, !passphrase.isEmpty else { return }
        trying = true
        problem = nil
        Task {
            await attempt(locked, passphrase: passphrase)
            trying = false
        }
    }

    /// Keeps the copy only while another passphrase may open it.
    private func attempt(_ copy: URL, passphrase: String?) async {
        do {
            let found = try await backup.examine(copy, passphrase: passphrase)
            current = await now()
            tried = found
        } catch BackupFile.Failure.needsPassphrase {
            locked = copy
            return
        } catch BackupFile.Failure.wrongPassphrase {
            problem = BackupFile.Failure.wrongPassphrase.message
            return
        } catch {
            problem = HealthBackup.failure(error).message
        }
        try? FileManager.default.removeItem(at: copy)
        forget()
    }

    private func forget() {
        if let locked { try? FileManager.default.removeItem(at: locked) }
        locked = nil
        passphrase = ""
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
