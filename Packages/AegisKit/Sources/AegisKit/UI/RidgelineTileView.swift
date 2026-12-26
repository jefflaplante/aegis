import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// The Ridgeline tile: stacked spectrum lines that flow back from the
/// front, drawn by the GPU. While listening it follows what the input hears
/// (the room's microphone, or on the Mac an audio interface). Not
/// listening, or with no sound, the lines settle flat and nothing is drawn
/// until sound comes back. The input runs only while the tile is on screen
/// and listening is on. Drag up or down on the lines to set how tall they
/// stand. Tap the caption to show what it costs the CPU and the GPU.
struct RidgelineTileView: View {
    /// How tall the lines stand: the tile of its own is tall, the strip in
    /// the now-playing tile short.
    var height: CGFloat = 190
    /// Lines only, no caption or controls, filling the space it is given:
    /// the band behind the Mac window's top. It follows the tile's own
    /// switches (listen, input, amplitude) and fades away when not
    /// listening or nothing comes in.
    var bare = false
    /// Lines from edge to edge, with no margin at the sides.
    var fullBleed = false
    /// The lines fade to nothing while no sound comes in, as the band
    /// does, rather than lying flat (the now-playing strip). The caption
    /// and controls stay.
    var fadesWhenSilent = false
    /// Whether the lines follow the sound gate (the band, the strip).
    private var gated: Bool { bare || fadesWhenSilent }
    @AppStorage(RidgelineTile.listenKey) private var listen = false
    @AppStorage(RidgelineTile.inputKey) private var input = ""
    #if os(macOS)
    @State private var inputs: [AudioInputs.Device] = []
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false
    /// The rows, shared by every Ridgeline view: one input feeds them all.
    private var feed: RidgelineFeed { RidgelineHub.shared.feed }
    @State private var problem: String?
    /// Why the input is not running just now, while the hub tries again.
    @State private var waiting: String?
    @State private var hearing: RoomSpectrumListener.Hearing = .stopped
    @State private var muted = false
    /// The Mac's own sound refused in Privacy & Security.
    @State private var captureDenied = false
    @State private var settled = true
    /// Bare only: the lines are shown. Set once sound has come in steadily
    /// for `bandLead`, so the rows have filled a little behind the newest;
    /// cleared as soon as it stops (quiet, silent, settling, not listening).
    @State private var bandShown = false
    /// When the current stretch of sound began, while there is one.
    @State private var soundSince: Date?
    static let bandLead: TimeInterval = 0.6
    @AppStorage(RidgelineTile.amplitudeKey) private var amplitude = RidgelineTile.defaultAmplitude
    /// The amplitude when the drag began, while one is under way.
    @State private var dragStart: Double?
    @AppStorage(RidgelineTile.statsKey) private var showStats = false
    @AppStorage(RidgelineTile.blurKey) private var blur = true
    @State private var meter = RidgelineTileView.makeMeter()
    @State private var stats: String?

    private var showing: Bool {
        onScreen && pageInView && AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
    }

    var body: some View {
        // The lines keep their full height; the caption and controls sit
        // under them, never over them.
        VStack(spacing: 6) {
        ZStack(alignment: .topLeading) {
            #if !os(watchOS)
            if RidgelineView.available {
                RidgelineView(
                    source: feed, color: Self.rgba(0x5BE1FF), front: Self.rgba(0xE6FAFF),
                    amplitude: Float(amplitude), paused: !showing || settled, blur: blur, fullBleed: fullBleed, meter: meter)
                    .contentShape(Rectangle())
                    .gesture(amplitudeDrag, including: bare ? .none : .all)
                    .opacity(fadesWhenSilent ? (bandShown ? 1 : 0) : 1)
                    .animation(.easeInOut(duration: bandShown ? 0.8 : 1.5), value: bandShown)
                    #if os(macOS)
                    .contextMenu {
                        if !bare { Toggle("Motion blur", isOn: $blur) }
                    }
                    #endif
            } else if !bare {
                Text("This device cannot draw the lines.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            #endif
            if !bare, showStats, let stats {
                Text(verbatim: stats)
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .padding(.leading, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, minHeight: bare ? 0 : Theme.scaled(height), maxHeight: bare ? .infinity : nil)
            if !bare {
            HStack(spacing: 8) {
                Text(verbatim: caption)
                    .font(Theme.mono(10))
                    .foregroundStyle(problem == nil && (waiting == nil || !listen) ? Theme.dim : Theme.warn)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture { showStats.toggle() }
                    .help("Show what Ridgeline costs the CPU and the GPU")
                #if os(macOS)
                inputMenu
                #endif
                Button {
                    problem = nil
                    settled = false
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
            .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: bare ? .infinity : nil)
        .opacity(bare ? (bandShown ? 1 : 0) : 1)
        .animation(.easeInOut(duration: bandShown ? 0.8 : 1.5), value: bandShown)
        .allowsHitTesting(!bare)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: RunKey(listening: listen && showing, input: input)) { await run(listening: listen && showing) }
        .onChange(of: showing) { _, now in if now { settled = false } }
        .task(id: showStats && showing) { await readStats(showStats && showing) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ridgeline, a moving spectrum of the music")
        .accessibilityHidden(bare)
    }

    /// Shows the band once sound has run `bandLead` without a break, and
    /// hides it the moment it is not sound: no lines while starting,
    /// settling, quiet or without input.
    private func gateBand(now: Date = Date()) {
        guard listen, hearing == .sound else {
            soundSince = nil
            if bandShown { bandShown = false }
            return
        }
        let since = soundSince ?? now
        if soundSince == nil { soundSince = now }
        if !bandShown, now.timeIntervalSince(since) >= Self.bandLead { bandShown = true }
    }

    private struct RunKey: Equatable {
        var listening: Bool
        var input: String
    }

    private var caption: String {
        if let dragStart, dragStart >= 0 { return String(format: "amplitude ×%.1f", amplitude) }
        if let problem { return problem }
        if !listen { return "off" }
        if let waiting, hearing == .stopped { return waiting }
        let state: String
        switch hearing {
        case .sound: state = "listening"
        case .quiet: state = "quiet"
        case .silent:
            // A refused system audio capture also delivers zeros: say where
            // to allow it.
            if input == RoomSpectrumListener.systemOutput {
                return captureDenied
                    ? "hearing nothing while sound plays · turn on Aegis in Privacy & Security > Screen & System Audio Recording"
                    : "nothing playing on this Mac"
            }
            state = muted ? "input muted" : "no signal"
        case .stopped: state = "starting"
        }
        let source = inputName.map { " · \($0)" } ?? ""
        return state + source
    }

    /// Up makes the lines taller, down shorter. On a touch screen the drag
    /// starts after a short hold, so a swipe still scrolls the page.
    private var amplitudeDrag: some Gesture {
        #if os(iOS)
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, let drag?) = value { dragged(drag.translation.height) }
            }
            .onEnded { _ in dragStart = nil }
        #else
        DragGesture(minimumDistance: 4)
            .onChanged { dragged($0.translation.height) }
            .onEnded { _ in dragStart = nil }
        #endif
    }

    private func dragged(_ dy: Double) {
        let start = dragStart ?? amplitude
        dragStart = start
        amplitude = RidgelineTile.amplitude(from: start, drag: dy)
    }

    /// The chosen input's name, when it is not the default.
    private var inputName: String? {
        #if os(macOS)
        guard !input.isEmpty else { return nil }
        if input == RoomSpectrumListener.systemOutput { return "this Mac" }
        return inputs.first { $0.uid == input }?.name ?? "input gone"
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// Which input to listen to: the default (the microphone) or another,
    /// such as an audio interface fed by a Sonos Port's line out.
    private var inputMenu: some View {
        Menu {
            Picker("Listen to", selection: $input) {
                Text("Default input").tag("")
                if #available(macOS 14.2, *) {
                    Text("This Mac's sound").tag(RoomSpectrumListener.systemOutput)
                }
                ForEach(inputs) { device in Text(device.name).tag(device.uid) }
                if !input.isEmpty, input != RoomSpectrumListener.systemOutput,
                   !inputs.contains(where: { $0.uid == input }) {
                    Text("Unplugged input").tag(input)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: Theme.scaled(12), weight: .semibold))
                .foregroundStyle(input.isEmpty ? Theme.dim : Theme.accent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose what Ridgeline listens to")
        .accessibilityLabel("Listen to")
        .onAppear { inputs = AudioInputs.list() }
        .simultaneousGesture(TapGesture().onEnded { inputs = AudioInputs.list() })
    }
    #endif

    /// Listens while asked to and on screen; stops when either ends. The
    /// input itself is the hub's, shared by every view that listens (the
    /// tile, the now-playing strip, the Mac's band): one engine per input,
    /// never two opening the same device.
    private func run(listening: Bool) async {
        #if !os(watchOS)
        let hub = RidgelineHub.shared
        guard listening else {
            hearing = .stopped
            waiting = nil
            bandShown = false
            soundSince = nil
            // Let the lines settle flat, then stop drawing.
            while !Task.isCancelled, !feed.settled {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if !Task.isCancelled { settled = true }
            return
        }
        // This run's own token: a run that ends late (a page change cancels
        // it and starts the next at once) leaves only itself, never the
        // join of the run after it.
        let token = hub.join(input: input, meter: meter)
        defer {
            hub.leave(token)
            if gated {
                bandShown = false
                soundSince = nil
            }
        }
        // What the caption says, and whether there is anything to draw.
        // The input keeps running when the lines are still, so it can tell
        // when sound comes back.
        #if os(macOS)
        var silenceAsked: Date?
        #endif
        while !Task.isCancelled {
            // Only a refusal that lasts turns listening off; a passing
            // failure is tried again by the hub and said in the caption.
            if let failed = hub.problem {
                problem = failed
                listen = false
                return
            }
            if waiting != hub.waiting { waiting = hub.waiting }
            hearing = feed.hearing
            #if os(macOS)
            if hearing != .silent {
                if muted { muted = false }
                if captureDenied { captureDenied = false }
                silenceAsked = nil
            } else if silenceAsked.map({ Date().timeIntervalSince($0) > 2 }) ?? true {
                silenceAsked = Date()
                let why = await Self.whySilent(input: input)
                guard !Task.isCancelled else { return }
                if muted != why.muted { muted = why.muted }
                if captureDenied != why.denied { captureDenied = why.denied }
            }
            #endif
            let still = feed.settled
            if still != settled { settled = still }
            if gated { gateBand() }
            // The band follows sound closely; the tile's caption need not.
            try? await Task.sleep(nanoseconds: gated ? 100_000_000 : 500_000_000)
        }
        #endif
    }

    #if os(macOS)
    /// Why an input gives nothing but zeros: it is muted, or the Mac's
    /// sound is refused to this app while others play. Not asked on the
    /// main thread: each answer is several calls to Core Audio's own
    /// process, and the window waited for all of them, ten times a second,
    /// whenever nothing was playing.
    private nonisolated static func whySilent(input: String) async -> (muted: Bool, denied: Bool) {
        await Task.detached(priority: .utility) {
            guard input == RoomSpectrumListener.systemOutput else {
                return (AudioInputs.muted(uid: input.isEmpty ? nil : input) == true, false)
            }
            guard #available(macOS 14.2, *) else { return (false, false) }
            return (false, SystemAudioTap.othersPlaying())
        }.value
    }
    #endif

    /// A meter that also feeds the app's metrics (Diagnostics, and the
    /// ridgeline_* lines of its export).
    private static func makeMeter() -> RidgelineMeter {
        let meter = RidgelineMeter()
        let registry = Perf.registry
        meter.onFrame = { registry.record(.ridgelineFrame, $0) }
        meter.onGPU = { registry.record(.ridgelineGPU, $0) }
        meter.onAnalysis = { registry.record(.ridgelineSpectrum, $0) }
        return meter
    }

    /// Once a second while shown: frames a second, then the share of one
    /// core the frames and the spectra took, the share of the GPU's time,
    /// and the whole app's CPU for comparison.
    private func readStats(_ on: Bool) async {
        guard on else { stats = nil; return }
        _ = meter.take()
        var cpu = RidgelineMeter.processCPUMs()
        var at = DispatchTime.now().uptimeNanoseconds
        stats = "measuring…"
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { break }
            let now = DispatchTime.now().uptimeNanoseconds
            let cpuNow = RidgelineMeter.processCPUMs()
            let app = Double(now) > Double(at) ? (cpuNow - cpu) / (Double(now - at) / 1e6) * 100 : 0
            cpu = cpuNow
            at = now
            stats = Self.describe(meter.take(), app: app)
        }
    }

    static func describe(_ r: RidgelineMeter.Reading, app: Double) -> String {
        func pct(_ v: Double) -> String { String(format: v < 10 ? "%.1f%%" : "%.0f%%", v) }
        var parts = [String(format: "%.0f fps", r.framesPerSecond)]
        parts.append("draw " + pct(r.frameCPUPercent))
        parts.append("gpu " + pct(r.gpuPercent))
        parts.append("fft " + pct(r.analysisCPUPercent))
        parts.append("app " + pct(app))
        return parts.joined(separator: " · ")
    }

    private static func rgba(_ hex: UInt32) -> SIMD4<Float> {
        SIMD4(Float((hex >> 16) & 0xFF) / 255, Float((hex >> 8) & 0xFF) / 255, Float(hex & 0xFF) / 255, 1)
    }
}
