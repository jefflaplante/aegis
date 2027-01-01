import AegisBackup
import AegisCore
import AegisDesign
import AegisScene
import AegisTraining
import SwiftUI

/// Under Trainer tools: where the clients are kept, and whether they can
/// be talked over with the assistant.
struct TrainerServerSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let desk = model.trainer() { Storage(model: model, desk: desk).id(ObjectIdentifier(desk)) }
    }

    /// Who a conversation about a client goes to.
    static func reader(_ offer: TrainerOffer?) -> String {
        guard let provider = offer?.provider else { return "the AI provider of your Conduit server" }
        return "\(offer?.model ?? "the model") at \(provider), through your Conduit server"
    }

    private struct Storage: View {
        let model: AppModel
        @ObservedObject var desk: TrainerModel
        @AppStorage(TrainerTools.coachKey) private var talks = false
        /// The switch was turned off, and the trainer is asked first.
        @State private var asking = false
        @State private var working = false
        @State private var problem: String?

        private var server: TrainerServerStatus { desk.server }
        private var device: String { HostApp.device }

        var body: some View {
            Divider().overlay(Theme.line)
            HUDLabel(text: "Where clients are kept", color: Theme.dim, size: 11)
            if desk.isDemo {
                note("In the demo they are kept nowhere.")
            } else if let offer = server.offer, !offer.available {
                note("On this \(device) only. \(offer.why.map { "Your Conduit server cannot keep them: \($0)." } ?? "")")
                files
            } else {
                HUDSwitch(title: "Keep clients on your Conduit server", isOn: Binding(get: { server.isKept && !asking }, set: change))
                    .disabled(working || server.offer == nil)
                if asking { ask } else if server.isKept { on } else { off }
            }
            if let problem = problem ?? server.problem {
                Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            if server.isOn, server.offer?.talks == true {
                Divider().overlay(Theme.line)
                HUDSwitch(title: "Assistant for clients", isOn: $talks)
                note("Each client gets a conversation of their own. It reads that client's training and program, and nothing of yours or of another client; your own conversations read nothing of theirs.")
                note("What it reads goes to \(TrainerServerSettings.reader(server.offer)): ask your client first. It is told \u{201C}the client\u{201D}, never the name.")
            } else if server.isOn {
                note("Your server has no AI provider for conversations about clients. Claude Code is not used for them, because it has tools of its own.")
            }
        }

        private func change(_ on: Bool) {
            problem = nil
            if on, !server.isKept { apply(true) } else { asking = !on }
        }

        private func apply(_ on: Bool) {
            (asking, working) = (false, true)
            Task {
                problem = await desk.keepOnServer(on)
                working = false
            }
        }

        @ViewBuilder private var on: some View {
            note("Your other devices show the same clients\(server.offer?.backedUp == true ? ", and the server's backups include them" : "").")
            note("There: programs, sessions, the names you gave, and the key that opens their files. You can read it, and the assistant only inside a conversation about that client.")
            if server.offer?.available == true, server.offer?.backedUp != true {
                Text("The server's backups do not include them: its reps plugin is not set to be backed up.")
                    .font(Theme.body(11)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if server.isSyncing || working { ProgressView().controlSize(.small) }
                note(server.isSyncing || working ? "Comparing with the server" : server.synced.map { "Last compared \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not compared yet")
            }
        }

        @ViewBuilder private var ask: some View {
            note("Turning this off copies everything to this \(device) first, then removes it from the server, with the conversations about your clients. Older server backups keep it until they rotate out.")
            note("Your other devices keep the copy they have. After this, a change on one is not seen on the others.")
            HStack(spacing: 8) {
                HUDButton(title: "Copy, then remove", tint: Theme.warn) { apply(false) }
                HUDButton(title: "Leave them there", tint: Theme.dim) { asking = false }
            }
        }

        @ViewBuilder private var off: some View {
            if working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    note("Copying")
                }
            }
            if server.wasRemoved {
                note("They are no longer on the server: another device removed them, or it is a new server. Turn this on to put this \(device)'s copy there.")
            }
            note("On this \(device) only. If it is lost, so are your clients, unless you have saved a file of them.")
            if !working { files }
        }

        private var files: some View {
            ClientBackupView(backup: model.clientBackup(desk), app: AppModel.clientVersion) { try model.restoreClients(desk) }
        }

        private func note(_ text: String) -> some View {
            Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}
