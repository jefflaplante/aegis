import AegisCore
import AegisDesign
import SwiftUI

/// The Ridgeline tile: stacked spectrum lines that flow back from the
/// front, drawn by the GPU. With the microphone on it follows what the room
/// hears (music on Sonos included); off, or in a quiet room, the lines
/// drift on their own. The microphone runs only while the tile is on
/// screen.
struct RidgelineTileView: View {
    @AppStorage(RidgelineTile.listenKey) private var listen = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false
    @State private var feed = RidgelineFeed()
    @State private var problem: String?
    @State private var hearing = false

    private var showing: Bool {
        onScreen && pageInView && AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            #if !os(watchOS)
            if RidgelineView.available {
                RidgelineView(
                    source: feed, color: Self.rgba(0x5BE1FF), front: Self.rgba(0xE6FAFF), paused: !showing)
            } else {
                Text("This device cannot draw the lines.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            #endif
            HStack(spacing: 8) {
                Text(verbatim: caption)
                    .font(Theme.mono(10))
                    .foregroundStyle(problem == nil ? Theme.dim : Theme.warn)
                    .lineLimit(1)
                Button {
                    problem = nil
                    listen.toggle()
                } label: {
                    Image(systemName: listen ? "mic.fill" : "mic.slash")
                        .font(.system(size: Theme.scaled(12), weight: .semibold))
                        .foregroundStyle(listen ? Theme.accent : Theme.dim)
                        .frame(width: max(Theme.minTarget, 26), height: max(Theme.minTarget, 26))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(listen ? "Stop listening to the room" : "Listen to the room to follow the music")
                .accessibilityLabel(listen ? "Stop listening" : "Listen to the room")
            }
            .padding(.trailing, 2)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.scaled(190))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: listen && showing) { await run(listening: listen && showing) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ridgeline, a moving spectrum of the music")
    }

    private var caption: String {
        if let problem { return problem }
        if !listen { return "drifting" }
        return hearing ? "listening" : "listening · quiet"
    }

    /// Listens while asked to and on screen; stops when either ends.
    private func run(listening: Bool) async {
        #if !os(watchOS)
        guard listening else {
            feed.listener?.stop()
            feed.listen(nil)
            hearing = false
            return
        }
        guard let listener = RoomSpectrumListener() else {
            problem = "no microphone"
            listen = false
            return
        }
        do {
            try await listener.start()
        } catch RoomSpectrumListener.Failure.denied {
            problem = "microphone is off for Aegis"
            listen = false
            return
        } catch {
            problem = "the microphone could not start"
            listen = false
            return
        }
        feed.listen(listener)
        // What the caption says, twice a second, until the task ends.
        while !Task.isCancelled {
            hearing = feed.hearing
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        listener.stop()
        if feed.listener === listener { feed.listen(nil) }
        #endif
    }

    private static func rgba(_ hex: UInt32) -> SIMD4<Float> {
        SIMD4(Float((hex >> 16) & 0xFF) / 255, Float((hex >> 8) & 0xFF) / 255, Float(hex & 0xFF) / 255, 1)
    }
}
