import AegisCore
import AegisDesign
import AegisFitness
import AegisTraining
import SwiftUI

/// Configuration overlay. Secrets are write-only here: a stored token or
/// auth key is never read back into a field, only replaced.
struct SettingsView: View {
    @State private var standaloneChosen = false
    @ObservedObject var model: AppModel

    @State private var draft: AppSettings
    /// Stored at once, outside the draft: see the Avatar panel.
    @AppStorage("aegis.avatar.canvas") private var canvasAvatar = false
    @State private var token = ""
    @State private var authKey = ""
    @Environment(\.openURL) private var openURL

    init(model: AppModel) {
        self.model = model
        self._draft = State(initialValue: model.settings)
    }

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Configuration", color: Theme.accent, size: 12)
                        Spacer()
                        HUDButton(title: "Close", tint: Theme.dim) { model.showSettings = false }
                    }

                    // Someone trying the app with no gateway of their own:
                    // offered until an address and a token are saved.
                    if model.demoActive {
                        Text("This is the demo: everything shown is invented and nothing is sent anywhere. Quit Aegis to leave it.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !model.isConfigured {
                        HUDPanel(title: "No gateway yet?") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Look around with invented content. Nothing is sent anywhere, and it lasts until you quit Aegis.")
                                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                HUDButton(title: "Try the demo") { model.startDemo() }
                            }
                        }
                    }

                    HUDPanel(title: "Gateway") {
                        HUDField(label: "Address", placeholder: "https://conduit.your-tailnet.ts.net", text: $draft.endpoint.baseURL)
                        HUDField(
                            label: "Access token",
                            placeholder: model.hasToken ? "Stored. Enter a new one to replace it." : "conduit_v1_…",
                            text: $token, secure: true)
                        if let certificate = model.untrustedCertificate {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(certificate.replacesTrusted
                                    ? "The gateway presented a different certificate from the one this device trusts. If you did not replace it (conduit tls regenerate), do not trust it."
                                    : "This gateway's certificate is not signed by an authority this device knows, which is normal for Conduit's own certificate. Compare the fingerprint with the output of \u{201C}conduit tls show\u{201D} on the gateway before trusting it.")
                                    .font(Theme.body(11)).foregroundStyle(Theme.warn)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(CertificateFingerprint.display(certificate.fingerprint))
                                    .font(Theme.mono(11)).foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                HUDButton(title: "Trust this certificate", tint: Theme.warn, prominent: true) {
                                    model.trustPresentedCertificate()
                                    draft.endpoint.pinnedFingerprint = model.settings.endpoint.pinnedFingerprint
                                    model.showSettings = false
                                }
                            }
                        }
                        HUDField(
                            label: "Certificate fingerprint (optional)",
                            placeholder: "Paste from \u{201C}conduit tls show\u{201D} to trust it in advance",
                            text: $draft.endpoint.pinnedFingerprint)
                        if draft.endpoint.isCleartextOffDevice {
                            Text("Plain http outside the tailnet would expose the token. Use https or turn the tailnet on.")
                                .font(Theme.body(11)).foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HUDPanel(title: "Tailnet", trailing: tailnetLabel) {
                        HUDSwitch(title: "Reach the gateway through the embedded tailnet", isOn: $draft.endpoint.useTailnet)
                        if draft.endpoint.useTailnet {
                            if !TailnetManager.isSupported {
                                Text("This build has no tailnet support. Run scripts/build-tailscalekit.sh, then rebuild.")
                                    .font(Theme.body(11)).foregroundStyle(Theme.warn)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text("Aegis joins your tailnet as its own device. Use the gateway's tailnet address above, for example https://conduit.your-tailnet.ts.net. If the Tailscale app already runs on this device, you can leave this off and use the same address.")
                                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HUDField(label: "Device name", placeholder: "aegis", text: $draft.tailnet.hostName)
                            HUDField(label: "Auth key (optional)", placeholder: "Leave empty to sign in with a browser", text: $authKey, secure: true)
                            HUDField(label: "Control server (optional)", placeholder: "Tailscale", text: $draft.tailnet.controlURL)
                            if case .needsLogin(let url) = model.tailnet {
                                HUDButton(title: "Approve this device", tint: Theme.warn, prominent: true) { openURL(url) }
                            }
                            if case .failed(let reason) = model.tailnet {
                                Text(reason)
                                    .font(Theme.body(11)).foregroundStyle(Theme.crit)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if TailnetManager.isSupported {
                                // For a device that was removed from the
                                // tailnet, or is stuck on an old key.
                                HUDButton(title: "Forget this device's tailnet identity") { model.resetTailnet() }
                            }
                        }
                    }

                    HUDPanel(title: "Voice") {
                        // Gateway voice is offered only where the gateway
                        // takes it (not on a household member's connection
                        // without voice).
                        let gatewayVoice = model.memberAccess.gatewayVoice
                        HUDLabel(text: "Listening")
                        HUDSegments(
                            options: gatewayVoice
                                ? [(value: SpeechInputMode.onDevice, label: "On device"), (value: SpeechInputMode.server, label: "Gateway")]
                                : [(value: SpeechInputMode.onDevice, label: "On device")],
                            selection: $draft.voice.input)
                        HUDLabel(text: "Speaking")
                        HUDSegments(
                            options: gatewayVoice
                                ? [(value: SpeechOutputMode.off, label: "Off"), (value: SpeechOutputMode.onDevice, label: "On device"), (value: SpeechOutputMode.server, label: "Gateway")]
                                : [(value: SpeechOutputMode.off, label: "Off"), (value: SpeechOutputMode.onDevice, label: "On device")],
                            selection: $draft.voice.output)
                        HUDSwitch(title: "Only answer aloud when I spoke", isOn: $draft.voice.speakOnlyVoiceTurns)
                        Text(verbatim: gatewayVoice
                            ? "On device keeps audio on this device. Gateway sends it to your Conduit server over the same connection, which may use a speech or AI service you set it up with."
                            : "Speech is recognized and spoken on this device. Gateway voice is not available on this connection.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HUDPanel(title: "Wake word") {
                        HUDSwitch(title: "Listen for the wake phrase", isOn: $draft.voice.wakeWordEnabled)
                        if draft.voice.wakeWordEnabled {
                            HUDField(
                                label: "Phrase",
                                placeholder: "Hey \(model.assistantName)",
                                text: $draft.voice.wakePhrase)
                            Text("Leave empty to use \u{201C}Hey\u{201D} plus the assistant\u{2019}s name from the gateway. Separate alternates with commas if the name is often misheard. The microphone stays on while the app is open; the phrase is recognized on this device and nothing is sent until it is heard.")
                                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HUDPanel(title: "When \(model.assistantName) replies") {
                        HUDSwitch(title: "Play a sound", isOn: $draft.replies.sound)
                        HUDSwitch(title: "Light up the edge of the window", isOn: $draft.replies.flash)
                        #if os(macOS)
                        HUDSwitch(
                            title: "Open the menu bar conversation when the window is not in view",
                            isOn: $draft.replies.openMenuBar)
                        #endif
                        Text("A reply that ends by asking you something is marked differently: two rising notes and an amber edge, not one note and a cyan one.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HUDPanel(title: "Split-flap boards") {
                        HUDSwitch(title: "Play the sound of the flaps", isOn: $draft.flapSound)
                        Text("A soft clack as a board changes. It mixes with other audio, and an iPhone or iPad set to silent stays silent.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Applied at once on the gateway, for every device:
                    // not part of what Save stores here.
                    if model.threadsSynced {
                        ThreadRetentionPanel(model: model)
                    }

                    if HealthSync.shared.available {
                        HUDPanel(title: "Health sync", trailing: HealthSync.shared.status.state.enabled ? "on" : "off") {
                            Text("Send figures from Apple Health on this iPhone to your Conduit server, for the Health page. Off until you switch it on, category by category. Read access, never write.")
                                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                            HUDButton(title: "Open Health sync", tint: Theme.dim) {
                                model.showSettings = false
                                model.showHealthSync = true
                            }
                            .accessibilityHint("Closes Config without saving and shows what is sent from Health")
                        }
                    }

                    if let line = model.pushSettingsLine {
                        HUDPanel(title: "Notifications") {
                            Text(line)
                                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                            if model.pushTestAvailable {
                                HUDButton(title: "Send a test notification", tint: Theme.dim) { model.sendTestPush() }
                                    .accessibilityHint("Asks the gateway to send a notification to this device")
                            }
                        }
                    }

                    HUDPanel(title: "Lab results") {
                        Text("Type in a report from your doctor or a lab. It is kept by the Health plugin on your Conduit server, not on this device.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HUDButton(title: "Add lab results", tint: Theme.dim) {
                            model.showSettings = false
                            model.showLabEntry = true
                        }
                        .accessibilityHint("Closes Config without saving and opens the form")
                    }

                    HUDPanel(title: "Kiosk") {
                        HUDSwitch(title: "Wall display: full screen, no controls", isOn: $draft.kiosk)
                        Text("Hides the window frame, buttons and the message box and keeps the screen awake, for a display with no keyboard or mouse. Turn the wake phrase on to talk to it. To get back here, hold the avatar for two seconds.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    #if os(iOS)
                    TrainingSettingsPanel(training: model.training())
                    #endif

                    #if canImport(Metal) && !os(watchOS)
                    if CoreMetalAvatar.available {
                        HUDPanel(title: "Avatar") {
                            HUDSwitch(title: "Draw the avatar the old way (canvas)", isOn: $canvasAvatar)
                            Text("The avatar is drawn by the graphics processor, which leaves the app free for everything else. Turn this on if it looks wrong or does not appear. It applies at once and is not part of what Save stores.")
                                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    #endif

                    #if os(iOS)
                    HUDPanel(title: "On this iPhone alone") {
                        Text("Aegis can also run without your server: training, nutrition and health kept on this iPhone, with data of its own. What is here for your server is left as it is, and nothing syncs while you try it. Back to your server from its Settings. The two can be merged under Data between modes, when you ask for it.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        if standaloneChosen {
                            Text("Close Aegis in the app switcher and open it again.")
                                .font(Theme.body(11)).foregroundStyle(Theme.warn)
                        } else {
                            HUDButton(title: "Use without the server", tint: Theme.dim) {
                                AppMode.choose(.standalone)
                                model.stopPush()
                                standaloneChosen = true
                            }
                        }
                    }
                    if !model.demoActive, model.isConfigured {
                        MergePanel(mode: .conduit) { MergeSetup.conduit(model) }
                    }
                    #endif

                    HUDPanel(title: "Privacy") {
                        Text(AegisPrivacy.summary)
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HUDButton(title: "Privacy policy", tint: Theme.dim) { openURL(AegisPrivacy.policyURL) }
                            .accessibilityHint("Opens the privacy policy in the browser")
                    }

                    // The app bundles the reference foods (foods.db) in either mode.
                    HUDPanel(title: "Food data") {
                        Text(Attributions.usda.text)
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HUDButton(title: Attributions.usda.name, tint: Theme.dim) { openURL(Attributions.usda.link) }
                    }

                    HUDPanel(title: "Diagnostics") {
                        Text("How long the app's own work takes: connecting, reading frames, streaming a reply, drawing it, loading pictures. Kept in memory since launch, on this device only.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HUDButton(title: "Open diagnostics", tint: Theme.dim) {
                            model.showSettings = false
                            model.showDiagnostics = true
                        }
                        .accessibilityHint("Closes Config without saving and shows the app's performance measurements")
                    }

                    HStack {
                        HUDLabel(text: "Aegis \(AppModel.versionDescription)", color: Theme.faint, size: 9)
                        Spacer()
                        HUDButton(title: "Save and connect", prominent: true) {
                            model.applySettings(
                                draft,
                                token: token.isEmpty ? nil : token,
                                tailnetAuthKey: authKey.isEmpty ? nil : authKey)
                            token = ""
                            authKey = ""
                            model.showSettings = false
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                // A drag that starts on a switch or a button scrolls too.
                .environment(\.pressesLetScroll, true)
            }
            // Escape closes it without saving, like the Close button.
            .background(
                Button("Close") { model.showSettings = false }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .transition(.opacity)
    }

    private var tailnetLabel: String {
        switch model.tailnet {
        case .off: return "off"
        case .unavailable: return "not in this build"
        case .starting: return "starting"
        case .needsLogin: return "needs approval"
        case .running(let address): return address ?? "up"
        case .failed: return "failed"
        }
    }
}

/// Config > Training: the unit new sets are entered in and the rest that
/// follows a set when neither the routine nor the exercise says. Kept in
/// the training store and applied at once: not part of what Save stores.
struct TrainingSettingsPanel: View {
    @ObservedObject var training: TrainingModel
    #if os(iOS)
    /// Kept on this iPhone (HeartRateSource), read when a session starts.
    @AppStorage(HeartRateSource.defaultsKey) private var heartSource = HeartRateSource.watch.rawValue
    #endif

    var body: some View {
        HUDPanel(title: "Training") {
            HUDLabel(text: "Units")
            HUDSegments(
                options: [(value: WeightUnit.lb, label: "Pounds (lb)"), (value: WeightUnit.kg, label: "Kilograms (kg)")],
                selection: Binding(
                    get: { training.settings.units },
                    set: { unit in
                        var settings = training.settings
                        settings.units = unit
                        training.save(settings)
                    }))
            HUDLabel(text: "Default rest")
            HStack(spacing: 10) {
                HUDButton(title: "-15 s", tint: Theme.dim) { setRest(training.settings.defaultRestS - 15) }
                Text(Fmt.clock(training.settings.defaultRestS))
                    .font(Theme.display(24)).foregroundStyle(Theme.text).monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Default rest, \(training.settings.defaultRestS) seconds")
                HUDButton(title: "+15 s", tint: Theme.dim) { setRest(training.settings.defaultRestS + 15) }
            }
            Text("New exercises start in these units; a set already logged keeps the unit it was entered in. The rest applies where neither the routine nor the exercise names one. Both apply at once and are not part of what Save stores.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            #if os(iOS)
            HUDLabel(text: "Heart rate from")
            HUDSegments(
                options: HeartRateSource.allCases.map { (value: $0, label: $0.label) },
                selection: Binding(
                    get: { HeartRateSource(rawValue: heartSource) ?? .watch },
                    set: { heartSource = $0.rawValue }))
            Text(heartSourceLine)
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            #endif
            if training.canSync {
                HUDSwitch(
                    title: "Sync with the reps plugin on your gateway",
                    isOn: Binding(
                        get: { training.settings.syncEnabled },
                        set: { enabled in
                            var settings = training.settings
                            settings.syncEnabled = enabled
                            training.save(settings)
                        }))
                Text(syncLine)
                    .font(Theme.body(11)).foregroundStyle(training.syncStatus.problem == nil ? Theme.dim : Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                if training.settings.syncEnabled {
                    HUDButton(title: training.isSyncing ? "Syncing" : "Sync now", tint: Theme.dim) {
                        training.requestSync(byHand: true)
                    }
                    .disabled(training.isSyncing)
                }
            }
        }
    }

    /// Where the sync stands, from the store: nothing is called synced
    /// that the server has not acknowledged.
    private var syncLine: String {
        let status = training.syncStatus
        guard status.enabled else { return "Off: sessions stay on this iPhone. Logging works the same either way." }
        var parts: [String] = []
        if let last = status.lastSyncedAt {
            parts.append("Last synced \(last.formatted(date: .abbreviated, time: .shortened)).")
        } else {
            parts.append("Not synced yet.")
        }
        parts.append("\(status.pending) waiting, \(status.refused.count) refused.")
        if !status.conflicts.isEmpty { parts.append("\(status.conflicts.count) changed in two places: choose in Training.") }
        if let problem = status.problem { parts.append(problem) }
        return parts.joined(separator: " ")
    }

    #if os(iOS)
    private var heartSourceLine: String {
        switch HeartRateSource(rawValue: heartSource) ?? .watch {
        case .watch:
            return "A session opens Aegis on your watch, which measures heart rate. With no watch answering in ten seconds, this iPhone runs the workout and AirPods with a heart rate sensor measure it."
        case .phone:
            return "This iPhone runs the workout from the start and the watch is not asked: AirPods with a heart rate sensor measure it while they are in. Needs iOS 26."
        }
    }
    #endif

    private func setRest(_ seconds: Int) {
        var settings = training.settings
        settings.defaultRestS = min(600, max(15, seconds))
        training.save(settings)
    }
}
