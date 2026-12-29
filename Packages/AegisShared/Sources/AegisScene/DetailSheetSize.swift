import AegisDesign
import SwiftUI

// How large a sheet of details is: a news article, a mail, an event, a
// workout, a journal's record. One rule for all of them, whoever draws the
// sheet (a list row's own details, a plugin's sheet over the window, Aegis
// Health's sheets), so that they do not drift apart again.
//
// On a Mac and an iPad it is the window, made smaller: the same shape,
// `share` of its size, and never past a box of `longest` by `shortest`
// points, which stands on end when the window does. On a phone, and in a
// narrow split of an iPad, it is the whole width.

public enum DetailSheetSize {
    /// How much of the window a sheet takes, each way.
    static let share: CGFloat = 0.85
    /// The largest a sheet gets, along the window's long side and across it.
    static let longest: CGFloat = 1200
    static let shortest: CGFloat = 900
    /// What fills less than this much of the sheet gets one of its own
    /// height, and not a mostly empty card.
    static let sparse: CGFloat = 0.5
    /// Lines of prose are no wider than this at the standard text size: the
    /// eye loses its place on the way back from a longer one.
    static let readingWidth: CGFloat = 860

    /// The sheet for a window of `window`: its shape, inside the limits.
    public static func fitted(in window: CGSize) -> CGSize {
        guard window.width > 0, window.height > 0 else { return CGSize(width: 900, height: 640) }
        let wide = window.width >= window.height
        let limit = CGSize(width: wide ? longest : shortest, height: wide ? shortest : longest)
        let scale = min(share, limit.width / window.width, limit.height / window.height)
        return CGSize(width: (window.width * scale).rounded(), height: (window.height * scale).rounded())
    }

    /// Whether content of this height takes a sheet of the whole height.
    /// Not yet measured counts as enough, so a sheet opens at its size.
    public static func fills(_ content: CGFloat?, of height: CGFloat) -> Bool {
        guard let content else { return true }
        return content >= height * sparse
    }
}

/// The window's size, for the sheets over it. A reference handed down the
/// environment: a window being resized redraws the open sheet, and not
/// everything that could open one.
@Observable
public final class WindowRoom {
    public internal(set) var size: CGSize
    /// Whether the window is wide and tall enough for a sheet with room
    /// around it: a Mac's, and an iPad's unless it is in a narrow split.
    public internal(set) var roomy: Bool

    public init(size: CGSize = .zero, roomy: Bool = WindowRoom.roomyByDefault) {
        self.size = size
        self.roomy = roomy
    }

    public static var roomyByDefault: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The size of a sheet of details over this window.
    public var sheet: CGSize { DetailSheetSize.fitted(in: size) }
}

private struct WindowRoomKey: EnvironmentKey {
    static let defaultValue = WindowRoom()
}

extension EnvironmentValues {
    public var windowRoom: WindowRoom {
        get { self[WindowRoomKey.self] }
        set { self[WindowRoomKey.self] = newValue }
    }
}

/// On the root of a window: measures it for the sheets over it.
public struct WindowRoomReader: ViewModifier {
    @State private var room = WindowRoom()
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var across
    @Environment(\.verticalSizeClass) private var down
    #endif

    public init() {}

    public func body(content: Content) -> some View {
        content
            .environment(\.windowRoom, room)
            .background {
                // The whole window: the keyboard does not make it smaller.
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        if room.size != size { room.size = size }
                    }
            }
            #if os(iOS)
            .onChange(of: across == .regular && down == .regular, initial: true) { _, roomy in
                if room.roomy != roomy { room.roomy = roomy }
            }
            #endif
    }
}

/// Sizes the system's own sheet by the rule above.
private struct DetailSheetFrame: ViewModifier {
    /// How tall what is in it is, once measured.
    let content: CGFloat?

    @Environment(\.windowRoom) private var room
    #if os(iOS)
    @State private var detent = PresentationDetent.large
    #endif

    func body(content view: Content) -> some View {
        #if os(macOS)
        view.frame(width: room.sheet.width, height: height)
        #else
        if room.roomy, #available(iOS 18.0, *) {
            view
                // The ideal size, and not a fixed one: with a sheet open, the
                // system may give it another size when the iPad is turned
                // (seen on iPadOS 27.3), and its content then fills that.
                // Opened again, it has the size of the rule.
                .frame(idealWidth: room.sheet.width, maxWidth: .infinity, idealHeight: height, maxHeight: .infinity)
                .presentationSizing(.fitted)
                .presentationBackground(Theme.void)
        } else {
            view
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
                .onChange(of: DetailSheetSize.fills(content, of: room.size.height), initial: true) { _, fills in
                    detent = fills ? .large : .medium
                }
        }
        #endif
    }

    private var height: CGFloat {
        let full = room.sheet.height
        guard let content, !DetailSheetSize.fills(content, of: full) else { return full }
        return min(full, max(content.rounded(.up), 240))
    }
}

/// Gives what is in it no more than `width`, and is only as wide as that
/// turns out: a `frame(maxWidth:)` would take the width whatever it holds.
private struct AtMostWide: Layout {
    let width: CGFloat

    private func narrowed(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { min($0, width) } ?? nil, height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(narrowed(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Prose in a sheet, in lines that can be read.
struct SheetProse: ViewModifier {
    @Environment(\.sceneListInSheet) private var inSheet

    func body(content: Content) -> some View {
        if inSheet { content.readingWidth() } else { content }
    }
}

extension View {
    /// Sizes a sheet of details to the window it is over. `content`: how
    /// tall what it shows is, once measured.
    public func detailSheet(content: CGFloat?) -> some View {
        modifier(DetailSheetFrame(content: content))
    }

    func readingWidth() -> some View {
        AtMostWide(width: DetailSheetSize.readingWidth * max(1, TextSize.scale)) { self }
    }
}
