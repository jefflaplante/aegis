import AegisScene
import AegisTraining
import SwiftUI

/// Settings > Trainer tools, in both apps. Applied at once: not part of
/// what Save stores.
public struct TrainerSettingsPanel: View {
    @AppStorage(TrainerTools.key) private var on = false

    public init() {}

    public var body: some View {
        HUDPanel(title: "Trainer tools") {
            HUDSwitch(title: "Show Clients and Programs", isOn: $on)
            Text("For someone who trains other people: write programs, send them, and follow the progress that clients send back. Turning it off hides them and deletes nothing.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
