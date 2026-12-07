import AegisCore
import SwiftUI
#if canImport(WebKit)
import WebKit
#endif

/// An `html` node: the agent's own HTML and CSS, static or, when the node
/// sets `scripts`, with its own inline scripts running.
///
/// How the page is held:
///
/// - Nothing is fetched from the network, scripts or not. The document's
///   content policy (HTMLPage.policy) allows inline styles, inline scripts
///   when asked for, `data:` images and fonts, and `media:NAME` images.
///   A `media:` address never leaves the app: it is answered here from the
///   gateway's media store, with this device's token, for the names the
///   node lists in `images` and for nothing else.
/// - Page scripts are off in the web view unless the node sets `scripts`.
/// - Every navigation after the first load is refused. A link to an http
///   or https address opens in the system browser. From a page with
///   scripts the user is asked first, with the address in full: a script
///   can follow a link by itself, and the address could carry what is on
///   the page.
/// - The page has no bridge to the app or the agent. The one message
///   handler belongs to the app's own height observer, which runs in a
///   script world the page cannot reach.
/// - No camera or microphone, no new windows, no stored data.
///
/// What a page script can still do: use this device's CPU and memory (in
/// WebKit's own process), and read what the agent put in that page.
///
/// The node is as tall as its content, measured by the app after each load
/// and whenever the content or the width changes, unless the agent gave it
/// a `height`: then it fills that and scrolls.
struct HTMLNodeView: View {
    let node: SceneNode

    @Environment(\.sceneLinksEnabled) private var linksEnabled
    @Environment(\.openURL) private var openURL
    @Environment(\.mediaFetch) private var fetch
    @State private var measured: CGFloat = 60
    @State private var pendingLink: URL?

    private var fixedHeight: Bool { node.number("height") != nil }
    private var scripts: Bool {
        if case .bool(let on)? = node.raw["scripts"] { return on }
        return false
    }

    var body: some View {
        #if canImport(WebKit)
        GeometryReader { geometry in
            HTMLWebView(
                markup: node.string("value") ?? "", textScale: Double(Theme.textScale),
                width: geometry.size.width, scrolls: fixedHeight, scripts: scripts,
                images: HTMLPage.mediaIDs(images: node.objects("images")), fetch: fetch,
                onHeight: { height in
                    let next = CGFloat(HTMLPage.clampedHeight(Double(height)))
                    if abs(next - measured) > 0.5 { measured = next }
                },
                onLink: { url in
                    guard linksEnabled else { return }
                    if scripts { pendingLink = url } else { openURL(url) }
                })
        }
        .frame(maxWidth: .infinity)
        .frame(height: fixedHeight ? nil : measured)
        .frame(maxHeight: fixedHeight ? .infinity : nil)
        .accessibilityLabel("HTML content")
        .confirmationDialog(
            "Open this link in your browser?",
            isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }),
            titleVisibility: .visible
        ) {
            if let url = pendingLink {
                Button("Open \(WebLink.host(url.absoluteString) ?? "link")") {
                    openURL(url)
                    pendingLink = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingLink = nil }
        } message: {
            // The whole address: what it would send is part of the decision.
            Text(pendingLink?.absoluteString ?? "")
        }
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

/// Answers `media:NAME` from the gateway's media store. Only names the
/// node listed are served, and only images.
@MainActor
final class HTMLMediaHandler: NSObject, WKURLSchemeHandler {
    var images: [String: String] = [:]
    var fetch: MediaFetch?
    /// Requests still wanted. Answering one WebKit has stopped raises an
    /// exception, so every answer checks here first.
    private var live: Set<ObjectIdentifier> = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        live.insert(key)
        guard let url = task.request.url, let name = HTMLPage.imageName(from: url),
              let id = images[name], let fetch
        else {
            fail(task, key)
            return
        }
        Task { @MainActor [weak self] in
            let loaded = try? await fetch(id)
            guard let self, self.live.contains(key) else { return }
            guard let loaded, loaded.mediaType.lowercased().hasPrefix("image/") else {
                self.fail(task, key)
                return
            }
            self.live.remove(key)
            task.didReceive(URLResponse(
                url: url, mimeType: loaded.mediaType, expectedContentLength: loaded.data.count, textEncodingName: nil))
            task.didReceive(loaded.data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        live.remove(ObjectIdentifier(task))
    }

    private func fail(_ task: any WKURLSchemeTask, _ key: ObjectIdentifier) {
        guard live.remove(key) != nil else { return }
        task.didFailWithError(URLError(.fileDoesNotExist))
    }
}

/// Receives the height the app's own observer reports. Held weakly by the
/// web view's configuration through this object, so the view can go away.
final class HTMLHeightReceiver: NSObject, WKScriptMessageHandler {
    var onHeight: (CGFloat) -> Void = { _ in }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let height = message.body as? Double { onHeight(CGFloat(height)) }
    }
}

struct HTMLWebView {
    let markup: String
    let textScale: Double
    let width: CGFloat
    let scrolls: Bool
    let scripts: Bool
    let images: [String: String]
    let fetch: MediaFetch?
    let onHeight: (CGFloat) -> Void
    let onLink: (URL) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loaded: Int?
        var width: CGFloat = 0
        /// Whether the page being loaded may run its own scripts.
        var scripts = false
        /// True from loadHTMLString until that load has been let through:
        /// the only navigation this view ever allows.
        var expectingLoad = false
        var onLink: (URL) -> Void = { _ in }
        let heights = HTMLHeightReceiver()
        var media: HTMLMediaHandler?

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            preferences.allowsContentJavaScript = scripts
            if expectingLoad, action.navigationType == .other, action.targetFrame?.isMainFrame == true {
                expectingLoad = false
                decisionHandler(.allow, preferences)
                return
            }
            // Anything else is the page trying to go somewhere. A followed
            // link opens in the browser when it is a web address; the rest
            // (redirects, script navigation, frames, other schemes) goes
            // nowhere.
            if action.navigationType == .linkActivated, let url = WebLink.url(action.request.url?.absoluteString) {
                onLink(url)
            }
            decisionHandler(.cancel, preferences)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
        }

        @MainActor
        func measure(_ webView: WKWebView) {
            // Run by the app; it works with page scripts off.
            webView.evaluateJavaScript(HTMLPage.measureScript) { [weak self] result, _ in
                if let height = result as? Double { self?.heights.onHeight(CGFloat(height)) }
            }
        }

        // No new windows (window.open, target=_blank): a link meant for a
        // new window is offered to the browser like any other.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if action.navigationType == .linkActivated, let url = WebLink.url(action.request.url?.absoluteString) {
                onLink(url)
            }
            return nil
        }

        // No camera or microphone for a page, whatever it asks.
        func webView(
            _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.deny)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    func makeWebView(coordinator: Coordinator) -> StaticWebView {
        let configuration = WKWebViewConfiguration()
        // Off unless the navigation policy turns it on for a page whose
        // node asked for scripts.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        // The app's own height observer, in a script world of its own.
        configuration.userContentController.addUserScript(WKUserScript(
            source: HTMLPage.heightObserver, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
            in: .defaultClient))
        configuration.userContentController.add(
            coordinator.heights, contentWorld: .defaultClient, name: HTMLPage.heightMessage)
        if !WKWebView.handlesURLScheme(HTMLPage.mediaScheme) {
            let media = HTMLMediaHandler()
            coordinator.media = media
            configuration.setURLSchemeHandler(media, forURLScheme: HTMLPage.mediaScheme)
        }
        let view = StaticWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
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
        coordinator.heights.onHeight = onHeight
        coordinator.onLink = onLink
        coordinator.media?.images = images
        coordinator.media?.fetch = fetch
        view.passesScroll = !scrolls
        #if !os(macOS)
        view.scrollView.isScrollEnabled = scrolls
        #endif

        var hasher = Hasher()
        hasher.combine(markup)
        hasher.combine(textScale)
        hasher.combine(scrolls)
        hasher.combine(scripts)
        hasher.combine(images)
        let signature = hasher.finalize()
        if coordinator.loaded != signature {
            coordinator.loaded = signature
            coordinator.width = width
            coordinator.scripts = scripts
            coordinator.expectingLoad = true
            view.loadHTMLString(
                HTMLPage.document(markup: markup, textScale: textScale, scrolls: scrolls, scripts: scripts),
                baseURL: nil)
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
