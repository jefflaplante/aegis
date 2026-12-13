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
struct MediaFetch: Sendable {
    let load: @Sendable (String) async throws -> (data: Data, mediaType: String)

    func callAsFunction(_ id: String) async throws -> (data: Data, mediaType: String) {
        try await load(id)
    }
}

private struct MediaFetchKey: EnvironmentKey {
    static let defaultValue: MediaFetch? = nil
}

extension EnvironmentValues {
    var mediaFetch: MediaFetch? {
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

    @Environment(\.mediaFetch) private var fetch

    private enum Phase {
        case loading
        case pixels(CGImage)
        case document(Data, String)
        case failed(String)
    }

    @State private var phase: Phase = .loading

    private var mediaID: String { node.string("media") ?? "" }
    private var cover: Bool { node.string("fit") == "cover" }
    /// A height the agent set: the picture fills it. Otherwise the picture
    /// takes the width it is given and the height its shape calls for.
    private var fixedHeight: CGFloat? { node.number("height").map { CGFloat($0) } }
    private var ratio: CGFloat { CGFloat(ImageSizing.aspectRatio(width: node.number("w"), height: node.number("h"))) }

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
        .task(id: mediaID) { await load() }
    }

    @ViewBuilder
    private var picture: some View {
        switch phase {
        case .pixels(let image):
            let natural = CGFloat(image.width)
            let shape = CGFloat(image.width) / CGFloat(max(1, image.height))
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
    private func placeholder(_ problem: String?) -> some View {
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
        phase = .loading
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
                } else if let image = ImagePrep.decode(data) {
                    phase = .pixels(image)
                } else {
                    phase = .failed("The image could not be decoded.")
                }
                return
            } catch {
                if Task.isCancelled { return }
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
