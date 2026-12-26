import AegisCore
import SwiftUI
#if canImport(WebKit)
import WebKit
#endif

/// Fetches an image from the gateway by media id. The app supplies it; a
/// scene drawn without one (a preview) shows the placeholder.
///
/// A struct, not a bare function type: passed through the environment and
/// on into a view, a function value loses its `@Sendable` in the compiler's
/// eyes, and the web view's scheme handler calls this from a task.
///
/// Equal to another of the same owner. A function cannot be compared, and
/// an environment value that cannot be is taken to have changed each time
/// it is set: set where the interface is built, it had every view of the
/// window that reads the environment looked at again whenever the model
/// said anything changed.
public struct MediaFetch: Sendable, Equatable {
    let owner: ObjectIdentifier
    let load: @Sendable (String) async throws -> (data: Data, mediaType: String)

    /// `owner` is whose function `load` is: the model.
    public init(owner: AnyObject, load: @escaping @Sendable (String) async throws -> (data: Data, mediaType: String)) {
        self.owner = ObjectIdentifier(owner)
        self.load = load
    }

    public static func == (lhs: MediaFetch, rhs: MediaFetch) -> Bool { lhs.owner == rhs.owner }

    public func callAsFunction(_ id: String) async throws -> (data: Data, mediaType: String) {
        try await load(id)
    }
}

private struct MediaFetchKey: EnvironmentKey {
    static let defaultValue: MediaFetch? = nil
}

extension EnvironmentValues {
    public var mediaFetch: MediaFetch? {
        get { self[MediaFetchKey.self] }
        set { self[MediaFetchKey.self] = newValue }
    }
}

/// A picture the agent put on a surface. The node names an image in the
/// gateway's store; the bytes are fetched from the gateway with this
/// device's token and drawn here. PNG, JPEG, TIFF and WebP are decoded to
/// pixels; SVG and GIF are drawn as documents (see `WebImage`).
struct SceneImageView: View {
    let node: SceneNode
    /// A list row's thumbnail (ListRichViews.swift): while the picture
    /// loads, or when it cannot be had, its place is an empty box with no
    /// words in it.
    var thumbnail = false

    @Environment(\.mediaFetch) private var fetch
    @Environment(\.displayScale) private var displayScale

    private enum Phase {
        case loading
        /// The picture `media`, decoded for the place it is drawn in.
        case pixels(DisplayImage, media: String)
        case document(Data, String)
        case failed(String)
    }

    /// What starts the load again: another picture, or a place that needs
    /// more or fewer pixels than the picture shown was decoded with.
    private struct LoadKey: Equatable {
        var media: String
        var side: Int?
    }

    /// The most pixels a side a picture is decoded at, whatever its place.
    private static let maxSide = 4096

    @State private var phase: Phase = .loading
    /// The widest the view has been: the width on offer for the picture.
    @State private var offered: CGFloat = 0

    private var mediaID: String { node.string("media") ?? "" }
    private var cover: Bool { node.string("fit") == "cover" }
    /// A height the agent set: the picture fills it. Otherwise the picture
    /// takes the width it is given and the height its shape calls for.
    private var fixedHeight: CGFloat? { node.number("height").map { CGFloat($0) } }
    private var ratio: CGFloat { CGFloat(ImageSizing.aspectRatio(width: node.number("w"), height: node.number("h"))) }

    /// Where the picture is drawn, for choosing how many pixels to decode.
    private var place: DisplayDecode.Place {
        DisplayDecode.Place(
            width: Double(offered), height: fixedHeight.map { Double($0) }, cover: cover,
            scale: Double(displayScale), cap: Self.maxSide)
    }

    /// The long side the picture shown should be decoded at for its place
    /// now; nil while none is shown.
    private var wantedSide: Int? {
        guard case .pixels(let shown, let media) = phase, media == mediaID else { return nil }
        return place.side(naturalWidth: shown.naturalWidth, naturalHeight: shown.naturalHeight)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            picture
                .accessibilityElement()
                .accessibilityLabel(node.string("alt") ?? "Image")
                .accessibilityAddTraits(.isImage)
            if let caption = node.string("caption"), !caption.isEmpty {
                Text(caption)
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { offered = max(offered, proxy.size.width) }
                .onChange(of: proxy.size.width) { _, width in offered = max(offered, width) }
        })
        .task(id: LoadKey(media: mediaID, side: wantedSide)) { await load() }
    }

    @ViewBuilder
    private var picture: some View {
        switch phase {
        case .pixels(let shown, _):
            // Laid out by the picture's own size; what is drawn may have
            // fewer pixels (it was decoded for this place).
            let image = shown.image
            let natural = CGFloat(shown.naturalWidth)
            let shape = shown.shape
            if let fixedHeight {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: cover ? .fill : .fit)
                    .frame(maxWidth: .infinity, maxHeight: fixedHeight)
                    .frame(height: fixedHeight)
                    .clipped()
            } else {
                // Shrinks to the width on offer; never drawn larger than
                // its own pixels, so a small icon stays small.
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(shape, contentMode: .fit)
                    .frame(maxWidth: natural, alignment: .leading)
            }
        case .document(let data, let mediaType):
            #if canImport(WebKit)
            WebImage(data: data, mediaType: mediaType, cover: cover)
                .frame(maxWidth: .infinity)
                .modifier(Shaped(height: fixedHeight, ratio: ratio))
                // A picture, not a page: scrolling passes through it.
                .allowsHitTesting(false)
            #else
            placeholder("This device cannot draw this kind of image.")
            #endif
        case .loading:
            placeholder(nil)
        case .failed(let reason):
            placeholder(reason)
        }
    }

    /// Holds the picture's place: its shape while loading, the reason when
    /// it cannot be shown.
    @ViewBuilder
    private func placeholder(_ problem: String?) -> some View {
        if thumbnail {
            Rectangle().fill(Theme.line.opacity(0.4)).frame(height: fixedHeight)
        } else {
            worded(problem)
        }
    }

    private func worded(_ problem: String?) -> some View {
        ZStack {
            ChamferedRect(cut: 8).fill(Theme.void.opacity(0.5))
            ChamferedRect(cut: 8).strokeBorder(problem == nil ? Theme.line : Theme.warn.opacity(0.5), lineWidth: 1)
            VStack(spacing: 4) {
                HUDLabel(text: problem == nil ? "Loading image" : "Image unavailable", color: problem == nil ? Theme.faint : Theme.warn, size: 9)
                if let problem {
                    Text(problem)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity)
        .modifier(Shaped(height: fixedHeight ?? (problem == nil ? nil : 84), ratio: ratio))
    }

    private func load() async {
        let id = mediaID
        guard MediaID.isValid(id) else {
            phase = .failed("The gateway sent no image for this node.")
            return
        }
        guard let fetch else {
            phase = .failed("Not connected to a gateway.")
            return
        }
        var showing = false
        if case .pixels(let shown, let media) = phase, media == id {
            // The picture is shown: it stays while it is decoded again for
            // a place that changed, and nothing happens when it fits.
            if shown.side == wantedSide { return }
            showing = true
        } else {
            phase = .loading
        }
        // Asked again while it is on screen: a tile kept from the last run
        // is drawn before the connection is up.
        var waits = MediaRetry.waits[...]
        while true {
            do {
                let (data, mediaType) = try await fetch(id)
                if Task.isCancelled { return }
                let kind = ImageKind.sniff(data) ?? ImageKind(mediaType: mediaType)
                if let kind, !kind.isRaster {
                    phase = .document(data, kind.mediaType)
                } else if let decoded = await DisplayDecode.decode(data, for: place) {
                    if Task.isCancelled { return }
                    phase = .pixels(decoded, media: id)
                } else if !showing {
                    phase = .failed("The image could not be decoded.")
                }
                return
            } catch {
                // A picture already shown stays as it is when its bytes
                // cannot be had again now.
                if Task.isCancelled || showing { return }
                guard MediaRetry.worthwhile(after: error) else {
                    phase = .failed(error.localizedDescription)
                    return
                }
                // Past the listed waits it keeps asking at the last one:
                // the gateway may be out of reach for a long while.
                let wait = waits.popFirst() ?? MediaRetry.waits.last ?? 60
                // The first tries are quiet; after that the reason shows
                // while it keeps trying.
                if waits.count < MediaRetry.waits.count - 3 { phase = .failed(error.localizedDescription) }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if Task.isCancelled { return }
            }
        }
    }
}

/// A fixed height when there is one, otherwise the height the width and
/// the picture's shape give.
private struct Shaped: ViewModifier {
    let height: CGFloat?
    let ratio: CGFloat

    func body(content: Content) -> some View {
        if let height {
            content.frame(height: height)
        } else {
            content.aspectRatio(ratio, contentMode: .fit)
        }
    }
}

#if canImport(WebKit)
/// Draws an SVG or a GIF. Neither has a native SwiftUI view on every
/// platform, and a GIF should keep moving, so the picture is shown by
/// WebKit as an `<img>`:
///
/// - an SVG loaded through `<img>` cannot run scripts or fetch anything,
///   whatever it contains;
/// - JavaScript is off for the page as well;
/// - the page's own policy allows nothing but that one inline image;
/// - nothing is loaded from the network: the bytes are in the page.
struct WebImage {
    let data: Data
    let mediaType: String
    let cover: Bool

    /// The whole page: one image filling it.
    var html: String {
        let fit = cover ? "cover" : "contain"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>html,body{margin:0;padding:0;width:100%;height:100%;background:transparent;overflow:hidden}
        img{display:block;width:100%;height:100%;object-fit:\(fit)}</style></head>
        <body><img alt="" src="data:\(mediaType);base64,\(data.base64EncodedString())"></body></html>
        """
    }

    final class Coordinator {
        /// What the view last loaded, so an unrelated redraw does not
        /// reload (and restart a GIF).
        var loaded: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        return view
    }

    @MainActor
    func update(_ view: WKWebView, coordinator: Coordinator) {
        var hasher = Hasher()
        hasher.combine(data)
        hasher.combine(mediaType)
        hasher.combine(cover)
        let signature = hasher.finalize()
        guard coordinator.loaded != signature else { return }
        coordinator.loaded = signature
        view.loadHTMLString(html, baseURL: nil)
    }
}

#if os(macOS)
extension WebImage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView() }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, coordinator: context.coordinator) }
}
#else
extension WebImage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView() }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, coordinator: context.coordinator) }
}
#endif
#endif
