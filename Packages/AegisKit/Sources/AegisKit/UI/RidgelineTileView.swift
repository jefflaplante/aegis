import AegisCore
import AegisDesign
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
    @AppStorage(RidgelineTile.listenKey) private var listen = false
    @AppStorage(RidgelineTile.inputKey) private var input = ""
    #if os(macOS)
    @State private var inputs: [AudioInputs.Device] = []
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false
    @State private var feed = RidgelineFeed()
    @State private var problem: String?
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
        ZStack(alignment: .bottomTrailing) {
            #if !os(watchOS)
            if RidgelineView.available {
                RidgelineView(
                    source: feed, color: Self.rgba(0x5BE1FF), front: Self.rgba(0xE6FAFF),
                    amplitude: Float(amplitude), paused: !showing || settled, blur: blur, fullBleed: fullBleed, meter: meter)
                    .contentShape(Rectangle())
                    .gesture(amplitudeDrag, including: bare ? .none : .all)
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
            if !bare {
            HStack(spacing: 8) {
                Text(verbatim: caption)
                    .font(Theme.mono(10))
                    .foregroundStyle(problem == nil ? Theme.dim : Theme.warn)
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
            }
        }
        .frame(maxWidth: .infinity, minHeight: bare ? 0 : Theme.scaled(height), maxHeight: bare ? .infinity : nil)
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

    /// Listens while asked to and on screen; stops when either ends.
    private func run(listening: Bool) async {
        #if !os(watchOS)
        guard listening else {
            feed.listener?.stop()
            feed.listen(nil)
            hearing = .stopped
            bandShown = false
            soundSince = nil
            // Let the lines settle flat, then stop drawing.
            while !Task.isCancelled, !feed.settled {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if !Task.isCancelled { settled = true }
            return
        }
        // A listener whose input stops delivering is replaced: the engine
        // or the system tap can stop under it (another app changing the
        // device's format, the default device changing), and a stopped one
        // never comes back by itself.
        while !Task.isCancelled {
            guard await listen(once: true) else { return }
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        #endif
    }

    /// Listens until the task ends (false) or the input stalls (true: start
    /// again).
    private func listen(once: Bool) async -> Bool {
        #if os(watchOS)
        return false
        #else
        guard let listener = RoomSpectrumListener(deviceUID: input, meter: meter) else {
            problem = "no microphone"
            listen = false
            return false
        }
        do {
            try await listener.start()
        } catch RoomSpectrumListener.Failure.denied {
            problem = "microphone is off for Aegis"
            listen = false
            return false
        } catch RoomSpectrumListener.Failure.deviceGone {
            problem = "that input is not connected"
            listen = false
            return false
        } catch RoomSpectrumListener.Failure.unsupported {
            problem = "needs macOS 14.2"
            listen = false
            return false
        } catch {
            problem = input == RoomSpectrumListener.systemOutput
                ? "could not hear this Mac" : "the microphone could not start"
            listen = false
            return false
        }
        // Ended while the input was starting (the window went out of view
        // and came back): a newer run owns the feed now, so this one must
        // not take it over and then empty it.
        guard !Task.isCancelled else {
            listener.stop()
            return false
        }
        feed.listen(listener)
        var restart = false
        // Twice a second until the task ends: what the caption says, and
        // whether there is anything to draw. The input keeps running when
        // the lines are still, so it can tell when sound comes back.
        while !Task.isCancelled {
            hearing = feed.hearing
            #if os(macOS)
            muted = hearing == .silent && input != RoomSpectrumListener.systemOutput
                && AudioInputs.muted(uid: input.isEmpty ? nil : input) == true
            if #available(macOS 14.2, *) {
                captureDenied = hearing == .silent && input == RoomSpectrumListener.systemOutput
                    && SystemAudioTap.othersPlaying()
            }
            #endif
            let still = feed.settled
            if still != settled { settled = still }
            if bare { gateBand() }
            if listener.stalled() {
                restart = true
                break
            }
            // The band follows sound closely; the tile's caption need not.
            try? await Task.sleep(nanoseconds: bare ? 100_000_000 : 500_000_000)
        }
        listener.stop()
        if bare {
            bandShown = false
            soundSince = nil
        }
        if feed.listener === listener { feed.listen(nil) }
        return restart
        #endif
    }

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
