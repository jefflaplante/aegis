#if os(watchOS)
import AegisDesign
import SwiftUI

/// The watch interface of Aegis Health: the Training session while one
/// runs, and between sessions how to start one. Nothing to talk to, and no
/// microphone.
public struct WatchTrainingView: View {
    @ObservedObject private var workout = WatchWorkout.shared
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some View {
        ZStack {
            Palette.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    if workout.running { WatchLiftingView(workout: workout) } else { idle }
                    if let fault = workout.fault {
                        Text(fault)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.crit)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
    }

    private var idle: some View {
        VStack(spacing: 8) {
            CoreView(phase: .idle, level: 0)
                // Not drawn while the wrist is down or another app is in front.
                .environment(\.coreViewPaused, scenePhase != .active)
                .frame(height: 96)
                .accessibilityHidden(true)
            Text("TRAINING")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.dim)
            Text("Start a session on your iPhone. It shows here while you lift.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
