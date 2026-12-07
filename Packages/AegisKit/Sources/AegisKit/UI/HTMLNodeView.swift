import AegisCore
import SwiftUI
#if canImport(WebKit)
import WebKit
#endif

/// An `html` node: the agent's own HTML and CSS, as a static page.
///
/// The page is held in three ways, any one of which would do for most of
/// it: page scripts are off in the web view; the document's content policy
/// (HTMLPage.policy) lets nothing be fetched or sent; and every navigation
/// after the first load is refused. A link to an http or https address
/// opens in the system browser, as other links on the canvas do.
///
/// The node is as tall as its content, measured by the app after each load
/// and width change, unless the agent gave it a `height`: then it fills
/// that and scrolls.
struct HTMLNodeView: View {
    let node: SceneNode

    @Environment(\.sceneLinksEnabled) private var linksEnabled
    @Environment(\.openURL) private var openURL
    @State private var measured: CGFloat = 60

    private var fixedHeight: Bool { node.number("height") != nil }

    var body: some View {
        #if canImport(WebKit)
        GeometryReader { geometry in
            HTMLWebView(
                markup: node.string("value") ?? "", textScale: Double(Theme.textScale),
                width: geometry.size.width, scrolls: fixedHeight,
                onHeight: { height in
                    let next = CGFloat(HTMLPage.clampedHeight(Double(height)))
                    if abs(next - measured) > 0.5 { measured = next }
                },
                onLink: { url in if linksEnabled { openURL(url) } })
        }
        .frame(maxWidth: .infinity)
        .frame(height: fixedHeight ? nil : measured)
        .frame(maxHeight: fixedHeight ? .infinity : nil)
        .accessibilityLabel("HTML content")
        #else
        Text("HTML content is not shown on this device.")
            .font(Theme.body(12))
            .foregroundStyle(Theme.faint)
        #endif
    }
}

#if canImport(WebKit)
/// A web view that leaves scrolling to whatever it sits in. A page that
/// is as tall as its content has nothing to scroll, and a web view that
/// keeps the wheel would stop the canvas under the pointer.
final class StaticWebView: WKWebView {
    var passesScroll = true
    #if os(macOS)
    override func scrollWheel(with event: NSEvent) {
        if passesScroll {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
    #endif
}

struct HTMLWebView {
    let markup: String
    let textScale: Double
    let width: CGFloat
    let scrolls: Bool
    let onHeight: (CGFloat) -> Void
    let onLink: (URL) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: Int?
        var width: CGFloat = 0
        /// True from loadHTMLString until that load has been let through:
        /// the only navigation this view ever allows.
        var expectingLoad = false
        var onHeight: (CGFloat) -> Void = { _ in }
        var onLink: (URL) -> Void = { _ in }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if expectingLoad, action.navigationType == .other, action.targetFrame?.isMainFrame == true {
                expectingLoad = false
                decisionHandler(.allow)
                return
            }
            // Anything else is the page trying to go somewhere. A link the
            // user clicked opens in the browser when it is a web address;
            // the rest (redirects, frames, other schemes) goes nowhere.
            if action.navigationType == .linkActivated, let url = WebLink.url(action.request.url?.absoluteString) {
                onLink(url)
            }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
        }

        @MainActor
        func measure(_ webView: WKWebView) {
            // Run by the app; page scripts stay off.
            webView.evaluateJavaScript(HTMLPage.measureScript) { [weak self] result, _ in
                if let height = result as? Double { self?.onHeight(CGFloat(height)) }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    func makeWebView(coordinator: Coordinator) -> StaticWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = StaticWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.allowsLinkPreview = false
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        return view
    }

    @MainActor
    func update(_ view: StaticWebView, coordinator: Coordinator) {
        coordinator.onHeight = onHeight
        coordinator.onLink = onLink
        view.passesScroll = !scrolls
        #if !os(macOS)
        view.scrollView.isScrollEnabled = scrolls
        #endif

        var hasher = Hasher()
        hasher.combine(markup)
        hasher.combine(textScale)
        hasher.combine(scrolls)
        let signature = hasher.finalize()
        if coordinator.loaded != signature {
            coordinator.loaded = signature
            coordinator.width = width
            coordinator.expectingLoad = true
            view.loadHTMLString(HTMLPage.document(markup: markup, textScale: textScale, scrolls: scrolls), baseURL: nil)
        } else if abs(coordinator.width - width) > 0.5 {
            // The same page at a new width wraps differently.
            coordinator.width = width
            coordinator.measure(view)
        }
    }
}

#if os(macOS)
extension HTMLWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> StaticWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: StaticWebView, context: Context) { update(view, coordinator: context.coordinator) }
}
#else
extension HTMLWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> StaticWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: StaticWebView, context: Context) { update(view, coordinator: context.coordinator) }
}
#endif
#endif
