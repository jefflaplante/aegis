import AegisCore
import AegisDesign
import AegisScene
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The passphrase that opens the owner's files on another device: typed
/// twice here, and after that only to restore there.
public struct PassphraseSheet: View {
    public enum Purpose: String, Identifiable {
        case first, change
        public var id: String { rawValue }
    }

    private let purpose: Purpose
    private let keys: BackupKeys
    private let onSet: () -> Void
    private let onClose: () -> Void

    public init(purpose: Purpose, keys: BackupKeys, onSet: @escaping () -> Void, onClose: @escaping () -> Void) {
        (self.purpose, self.keys, self.onSet, self.onClose) = (purpose, keys, onSet, onClose)
    }

    @State private var first = ""
    @State private var again = ""
    @State private var working = false
    @State private var problem: String?

    public var body: some View {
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
        #if os(macOS)
        .frame(width: 520, height: 560)
        #endif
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
                try await BackupFile.offMain { try keys.setPassphrase(passphrase) }
                onSet()
            } catch {
                problem = BackupFile.Failure.of(error).message
            }
            working = false
        }
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

public struct ExportedFile: Identifiable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public var id: String { url.path }
}

#if os(iOS)
/// The system's share sheet, which also says whether the file went anywhere.
public struct ShareSheet: UIViewControllerRepresentable {
    private let url: URL
    private let done: (Bool) -> Void

    public init(url: URL, done: @escaping (Bool) -> Void) { (self.url, self.done) = (url, done) }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { how, completed, _, _ in done(completed && how != .copyToPasteboard) }
        sheet.excludedActivityTypes = [.copyToPasteboard]
        return sheet
    }

    public func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
