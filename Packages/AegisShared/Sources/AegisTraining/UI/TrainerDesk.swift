import AegisCore
import AegisDesign
import SwiftUI

/// Training with the trainer tools' switch over it: Mine, Clients,
/// Programs. With the tools off it is the owner's training and nothing
/// else, as if they did not exist.
public struct TrainerDesk<Mine: View>: View {
    @ObservedObject private var model: TrainingModel
    private let mine: Mine
    @AppStorage(TrainerTools.key) private var on = false
    @State private var part = TrainerPart.mine

    public init(model: TrainingModel, @ViewBuilder mine: () -> Mine) {
        self.model = model
        self.mine = mine()
    }

    private var shown: TrainerPart { on ? part : .mine }

    public var body: some View {
        VStack(spacing: 0) {
            // A session or an editor has the screen to itself.
            if on, shown != .mine || model.route == nil {
                TSegments(options: TrainerPart.allCases.map { (value: $0, label: $0.title) }, selection: $part)
                    .padding(.bottom, 10)
            }
            switch shown {
            case .mine: mine
            case .clients: TrainerPage(title: "Clients", words: "No clients yet.")
            case .programs: TrainerPage(title: "Programs", words: "No programs yet.")
            }
        }
        .onChange(of: on) { _, on in if !on { part = .mine } }
        // A received programme is in the owner's own training.
        .onReceive(model.$received) { if $0 != nil { part = .mine } }
    }
}

/// Says on every page with a client's data that it is that, and not the
/// owner's.
struct ClientDataStrip: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock").font(TrainingStyle.icon(11)).accessibilityHidden(true)
            Text("Client data. On this \(HostApp.device) only, apart from your own.")
                .font(TrainingStyle.body(12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(TrainingTint.client)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(TrainingTint.client.opacity(0.08))
        .overlay(alignment: .leading) { Rectangle().fill(TrainingTint.client).frame(width: 3) }
    }
}

struct TrainerPage: View {
    let title: String
    let words: String

    var body: some View {
        TScreen {
            ClientDataStrip()
            TPanel(title: title, tint: TrainingTint.client) {
                Text(words).font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
            }
        }
    }
}
