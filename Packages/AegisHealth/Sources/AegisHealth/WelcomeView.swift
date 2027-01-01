import AegisBackup
import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// The first launch: what the app is, where the data stays, and the ways
/// to begin.
struct WelcomeView: View {
    let backup: HealthBackup
    /// Begin, with the sample data or without.
    let begin: (Bool) -> Void
    /// Begin with the data of a file that was tried and chosen.
    let restored: () -> Void

    @State private var restoring = false

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HUDLabel(text: HostApp.name, color: Theme.text, size: 20)
                    line("dumbbell.fill", "Training", HostApp.device == "iPad" ? "Routines, sets and rests, with your heart rate from AirPods." : "Routines, sets and rests, with your heart rate from Apple Watch.")
                    line("fork.knife", "Nutrition", "Food, water, caffeine and supplements, and a target that follows your weight.")
                    line("heart.fill", "Health", "Sleep, heart, activity and lab results, drawn from Apple Health.")
                    HUDPanel(title: "On this \(HostApp.device) only") {
                        Text("No account and no server. What you log stays on this \(HostApp.device) and is not in your iCloud backup, so save a backup file now and then. An optional coach, off until you set it up with your own Anthropic key, sends Anthropic what you ask it.")
                            .font(Theme.body(13)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HUDButton(title: "Start", symbol: "arrow.right", prominent: true) { begin(false) }
                        HUDButton(title: "Look at sample data", symbol: "eye", tint: Theme.dim) { begin(true) }
                        HUDButton(title: "Restore from a file", symbol: "arrow.counterclockwise", tint: Theme.dim) { restoring = true }
                        Text("The sample is invented and kept apart. Settings switches back to your own data.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 28)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $restoring) {
            RestoreSheet(backup: backup, now: { nil }) {
                restoring = false
                restored()
            } onClose: { restoring = false }
        }
    }

    private func line(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: Theme.scaled(16))).foregroundStyle(Theme.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HUDLabel(text: title, color: Theme.text, size: 12)
                Text(text).font(Theme.body(14)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
