import AegisCore
import AegisScene
import SwiftUI

/// How far down the home screen's clock reaches, in window (global)
/// coordinates: the Mac's Ridgeline band stops there. Global, because a
/// named space set above the stage is not seen through its hosting.
struct HomeClockBottomKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

#if os(macOS)
/// What spot is playing, for the strip by the corner buttons and the band
/// behind the window's top: shown only while music plays. A pause pressed
/// on the strip keeps it a minute, so the same button can start it again.
@MainActor
enum HeaderMusic {
    static let keepAfterPause: TimeInterval = 60

    static func shown(_ now: NowPlaying?, pausedHereAt: Date?, at time: Date = Date()) -> NowPlaying? {
        guard let now else { return nil }
        if now.playing { return now }
        if let pausedHereAt, time.timeIntervalSince(pausedHereAt) < keepAfterPause { return now }
        return nil
    }
}

/// The strip on the Mac's corner row: the cover, play or pause, and the
/// track. Small, one line, as tall as the corner buttons.
struct NowPlayingStrip: View {
    let model: AppModel
    let now: NowPlaying
    let onPause: () -> Void
    /// What a press asked for, shown until spot's tile says so (or a few
    /// seconds pass): the button answers at once.
    @State private var asked: Bool?
    private var playing: Bool { asked ?? now.playing }

    /// The tile's cover, drawn small by the scene's own image view (which
    /// loads the media from the gateway).
    private var coverNode: SceneNode? {
        guard var raw = now.cover else { return nil }
        raw["width"] = .number(18)
        raw["height"] = .number(18)
        raw["fit"] = .string("cover")
        raw.removeValue(forKey: "alt")
        return SceneNode(raw: raw, path: "header.cover")
    }

    var body: some View {
        HStack(spacing: 7) {
            if let cover = coverNode {
                SceneNodeView(node: cover)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .allowsHitTesting(false)
            }
            Button {
                if playing { onPause() }
                let want = !playing
                asked = want
                model.activate(actionID: now.toggleActionID, widgetID: now.widgetID, plugin: true)
                Task {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    if asked == want { asked = nil }
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: Theme.scaled(10), weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(playing ? "Pause" : "Play")
            .accessibilityLabel(playing ? "Pause" : "Play")
            HStack(spacing: 4) {
                Text(verbatim: now.title)
                    .font(Theme.body(11).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    // The title keeps its room; the artist gives way first.
                    .layoutPriority(1)
                if let subtitle = now.subtitle {
                    Text(verbatim: "· " + subtitle)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        // No outline, and as wide as what it shows: it shrinks (the artist
        // first, then the title) only when the row runs out of room.
        .frame(height: 24)
        .padding(.trailing, 6)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: now.playing) { _, tile in if asked == tile { asked = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing: \(now.title)")
    }
}

/// Ridgeline behind the top of the home column, from the window's top
/// edge to the clock's bottom: faded, under everything, fading in at the
/// top and out at the clock line. It follows the Ridgeline tile's switches
/// and fades to nothing when not listening or nothing comes in.
struct HeaderRidgelineBand: View {
    var body: some View {
        RidgelineTileView(bare: true, fullBleed: true)
            .opacity(0.4)
            .mask(LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.2),
                    .init(color: .black, location: 0.8),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom))
            // And at both sides, to blend into the window's edges.
            .mask(LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .leading, endPoint: .trailing))
            .allowsHitTesting(false)
    }
}
#endif
