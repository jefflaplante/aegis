import AegisCore
import AegisDesign
import AegisScene
import SwiftUI
import UniformTypeIdentifiers

/// The clients of this device out into a file, and back.
public struct ClientBackupView: View {
    private enum Sheet: Identifiable {
        case passphrase(PassphraseSheet.Purpose), restore, share(URL)
        var id: String {
            switch self {
            case .passphrase(let purpose): purpose.id
            case .restore: "restore"
            case .share: "share"
            }
        }
    }

    private let backup: ClientBackup
    private let app: String
    /// The examined file's clients are to take the place of those here.
    private let onRestore: () throws -> Void
    @State private var making = false
    @State private var sheet: Sheet?
    @State private var saveNext = false
    @State private var moving: URL?
    @State private var problem: String?
    @State private var made: Date?
    @State private var passphraseSet: Date?

    public init(backup: ClientBackup, app: String, onRestore: @escaping () throws -> Void) {
        (self.backup, self.app, self.onRestore) = (backup, app, onRestore)
        _made = State(initialValue: backup.made)
        _passphraseSet = State(initialValue: backup.keys.passphraseSet)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            note("\(made.map { "Last file saved \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "No file saved yet.") It is encrypted. This \(HostApp.device) opens its own; anywhere else it needs your passphrase.")
            FlowButtons {
                HUDButton(title: making ? "Making the file" : "Back up clients", symbol: "square.and.arrow.up", enabled: !making) {
                    if passphraseSet == nil { sheet = .passphrase(.first) } else { Task { await make() } }
                }
                HUDButton(title: "Restore clients", symbol: "arrow.counterclockwise", tint: Theme.dim) { sheet = .restore }
                if passphraseSet != nil {
                    HUDButton(title: "Change the passphrase", symbol: "key", tint: Theme.dim) { sheet = .passphrase(.change) }
                }
            }
            if let problem {
                Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $sheet, onDismiss: {
            guard saveNext else { return }
            saveNext = false
            Task { await make() }
        }) { sheet in
            switch sheet {
            case .passphrase(let purpose):
                PassphraseSheet(purpose: purpose, keys: backup.keys) {
                    passphraseSet = backup.keys.passphraseSet
                    problem = nil
                    saveNext = purpose == .first
                    self.sheet = nil
                } onClose: { self.sheet = nil }
            case .restore:
                RestoreClientsSheet(backup: backup, onRestore: onRestore) { self.sheet = nil }
            case .share(let url):
                #if os(iOS)
                ShareSheet(url: url) { saved in
                    done(url, saved: saved)
                    self.sheet = nil
                }
                #else
                EmptyView()
                #endif
            }
        }
        #if os(macOS)
        .fileMover(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), file: moving) { result in
            guard let url = moving else { return }
            if case .failure(let error) = result { problem = "The file was not saved: \(error.localizedDescription)" }
            if case .success = result { done(url, saved: true) } else { done(url, saved: false) }
            moving = nil
        } onCancellation: {
            if let moving { done(moving, saved: false) }
            moving = nil
        }
        #endif
    }

    private func done(_ url: URL, saved: Bool) {
        try? FileManager.default.removeItem(at: url)
        guard saved else { return }
        backup.saved()
        made = backup.made
    }

    private func make() async {
        making = true
        defer { making = false }
        problem = nil
        do {
            let url = try await backup.make(app: app)
            #if os(iOS)
            sheet = .share(url)
            #else
            moving = url
            #endif
        } catch BackupFile.Failure.noPassphraseSet {
            passphraseSet = nil
            sheet = .passphrase(.first)
        } catch {
            problem = "The file could not be made: \(BackupFile.Failure.of(error).message)"
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// Side by side where they fit, else one under another.
private struct FlowButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

/// Choose a file, see what is in it beside what is here, then decide.
private struct RestoreClientsSheet: View {
    let backup: ClientBackup
    let onRestore: () throws -> Void
    let onClose: () -> Void

    @State private var choosing = false
    @State private var trying = false
    @State private var tried: ClientBackup.Tried?
    @State private var here: (clients: Int, sessions: Int)?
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
                        HUDLabel(text: "Restore clients", color: Theme.text, size: 13)
                        Spacer()
                        HUDButton(title: "Cancel", tint: Theme.dim, action: onClose)
                    }
                    if let tried { decision(tried) } else { choice }
                }
                .padding(18)
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 480)
        #endif
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(trying)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            drop()
            attempt { try await BackupFile.copy(url) }
        }
        .onDisappear {
            drop()
            backup.forget()
        }
    }

    private var choice: some View {
        HUDPanel(title: locked == nil ? "Client file" : "Passphrase") {
            if let locked {
                text("This file was saved on another device, or before the app was installed here. Type the passphrase it was saved with.")
                HUDField(label: "Passphrase", text: $passphrase, secure: true, autofocus: true) { attempt { locked } }
                HUDButton(title: trying ? "Opening the file" : "Open the file", symbol: "key", prominent: !passphrase.isEmpty,
                          enabled: !trying && !passphrase.isEmpty) { attempt { locked } }
            } else {
                text("Choose a file of clients that \(HostApp.name) saved. It is checked first, and nothing changes until you confirm.")
            }
            HUDButton(title: trying && locked == nil ? "Checking the file" : locked == nil ? "Choose a file" : "Choose another file", symbol: "folder",
                      tint: locked == nil ? Theme.accent : Theme.dim, prominent: locked == nil, enabled: !trying) { choosing = true }
            if let problem {
                Text("\(problem) Nothing was changed.").font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func decision(_ tried: ClientBackup.Tried) -> some View {
        HUDPanel(title: "Client file", trailing: tried.made.formatted(date: .abbreviated, time: .shortened)) {
            text("In the file: \(words(tried.clients, tried.sessions)).")
            if let here { text("Here now: \(words(here.clients, here.sessions)).") }
        }
        HUDPanel(title: "What happens", tint: Theme.warn) {
            text("Every client and program here is replaced by what is in the file. The two are not put together. Your own training is not touched.")
            HUDButton(title: here?.clients == 0 ? "Use this file" : "Replace my clients", symbol: "arrow.counterclockwise", tint: Theme.warn, prominent: true) {
                do {
                    try onRestore()
                    onClose()
                } catch {
                    self.tried = nil
                    problem = BackupFile.Failure.of(error).message
                }
            }
        }
    }

    private func words(_ clients: Int, _ sessions: Int) -> String {
        "\(clients) \(clients == 1 ? "client" : "clients"), \(sessions) \(sessions == 1 ? "session" : "sessions")"
    }

    /// Keeps the copy only while another passphrase may open it.
    private func attempt(_ file: @escaping () async throws -> URL) {
        guard !trying else { return }
        trying = true
        problem = nil
        Task {
            defer { trying = false }
            do {
                let copy = try await file()
                locked = copy
                let found = try await backup.examine(copy, passphrase: passphrase.isEmpty ? nil : passphrase)
                here = try? await backup.counts()
                tried = found
                drop()
            } catch BackupFile.Failure.needsPassphrase {
            } catch BackupFile.Failure.wrongPassphrase {
                problem = BackupFile.Failure.wrongPassphrase.message
            } catch {
                problem = BackupFile.Failure.of(error).message
                drop()
            }
        }
    }

    private func drop() {
        if let locked { try? FileManager.default.removeItem(at: locked) }
        locked = nil
        passphrase = ""
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}
