import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// The first launch: what the app is, where the data stays, and two ways
/// to begin.
struct WelcomeView: View {
    /// Begin, with the sample data or without.
    let begin: (Bool) -> Void

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HUDLabel(text: HostApp.name, color: Theme.text, size: 20)
                    line("dumbbell.fill", "Training", "Routines, sets and rests, with your heart rate from Apple Watch.")
                    line("fork.knife", "Nutrition", "Food, water, caffeine and supplements, and a target that follows your weight.")
                    line("heart.fill", "Health", "Sleep, heart, activity and lab results, drawn from Apple Health.")
                    HUDPanel(title: "On this iPhone only") {
                        Text("No account and no server. What you log stays on this iPhone and is not in your iCloud backup, so save a backup file now and then.")
                            .font(Theme.body(13)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HUDButton(title: "Start", symbol: "arrow.right", prominent: true) { begin(false) }
                        HUDButton(title: "Look at sample data", symbol: "eye", tint: Theme.dim) { begin(true) }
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
