import AegisCore
import Foundation
import SwiftUI

public struct ChatItem: Identifiable, Equatable, Sendable {
    public enum Role: Sendable { case user, assistant, notice, fault }

    public let id: String
    public var role: Role
    public var text: String
    public var streaming: Bool

    public init(id: String = UUID().uuidString, role: Role, text: String, streaming: Bool = false) {
        self.id = id
        self.role = role
        self.text = text
        self.streaming = streaming
    }
}

public struct ToolActivity: Identifiable, Equatable, Sendable {
    public enum Phase: Sendable { case running, done, failed }

    public let id: String
    public var name: String
    public var phase: Phase
}

/// What the core visual should express right now.
public enum CorePhase: Equatable, Sendable {
    case offline, idle, listening, thinking, speaking

    public static func resolve(connection: ConnectionState, busy: Bool, listening: Bool, speaking: Bool) -> CorePhase {
        if listening { return .listening }
        if speaking { return .speaking }
        if connection != .online { return .offline }
        return busy ? .thinking : .idle
    }
}

/// The session the window is showing, readable from the connection's
/// reconnect path (which runs off the main actor).
private final class SessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?

    init(_ key: String?) { self.key = key }

    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return key }
        set { lock.lock(); key = newValue; lock.unlock() }
    }
}

/// The app's single source of truth: connection, conversation, surface and
/// voice. Views read it and call its intent methods; nothing else talks to
/// the network.
@MainActor
public final class AppModel: ObservableObject {
    @Published public var settings: AppSettings
    @Published public private(set) var connection: ConnectionState = .idle
    @Published public private(set) var tailnet: TailnetStatus = .off
    @Published public private(set) var assistantName = "Aegis"
    @Published public private(set) var items: [ChatItem] = []
    @Published public private(set) var activity: [ToolActivity] = []
    @Published public private(set) var surface = SurfaceState()
    @Published public private(set) var busy = false
    @Published public private(set) var hasToken: Bool
    @Published public var showSettings = false

    public let voice = VoiceController()

    private let store: SettingsStore
    private var gateway: GatewayConnection?
    private var httpSession: URLSession?
    private var connectTask: Task<Void, Never>?
    private var sessionKey: String? { didSet { sessionBox.value = sessionKey } }
    private let sessionBox: SessionBox
    private var voiceCapabilities = VoiceCapabilities.none
    private var spokenRequests: Set<String> = []
    private var lastSyncRequest = Date.distantPast

    private static let sessionDefaultsKey = "aegis.session.v1"
    private static let maxItems = 400

    public init(store: SettingsStore = .shared) {
        self.store = store
        self.settings = store.load()
        self.hasToken = !(Keychain.read(.gatewayToken) ?? "").isEmpty
        let saved = UserDefaults.standard.string(forKey: Self.sessionDefaultsKey)
        self.sessionBox = SessionBox(saved)
        self.sessionKey = saved
    }

    public var isConfigured: Bool {
        hasToken && settings.endpoint.normalizedBase != nil
    }

    // MARK: Settings

    public func applySettings(_ next: AppSettings, token: String?, tailnetAuthKey: String?) {
        settings = next
        store.save(next)
        if let token {
            Keychain.write(.gatewayToken, token.trimmingCharacters(in: .whitespacesAndNewlines))
            hasToken = !(Keychain.read(.gatewayToken) ?? "").isEmpty
        }
        if let tailnetAuthKey {
            Keychain.write(.tailnetAuthKey, tailnetAuthKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        connect()
    }

    // MARK: Connection

    public func connect() {
        disconnect()
        let endpoint = settings.endpoint
        guard let url = endpoint.webSocketURL else {
            connection = .failed(reason: "Set the gateway address in Settings.")
            return
        }
        guard let token = Keychain.read(.gatewayToken), !token.isEmpty else {
            connection = .failed(reason: "Add a gateway token in Settings.")
            return
        }
        guard !endpoint.isCleartextOffDevice else {
            connection = .failed(reason: "Refusing to send the token over plain HTTP outside the tailnet. Use https, or turn the tailnet on.")
            return
        }
        connection = .connecting

        let tailnetSettings = settings.tailnet
        connectTask = Task { [weak self] in
            var session = URLSession(configuration: .ephemeral)
            if endpoint.useTailnet {
                await TailnetManager.shared.onStatus { status in
                    Task { @MainActor [weak self] in self?.tailnet = status }
                }
                do {
                    session = try await TailnetManager.shared.start(
                        hostName: tailnetSettings.hostName,
                        controlURL: tailnetSettings.controlURL,
                        authKey: Keychain.read(.tailnetAuthKey))
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.connection = .failed(reason: error.localizedDescription)
                    return
                }
            }
            guard let self, !Task.isCancelled else { return }

            let box = self.sessionBox
            let clientName = Self.clientName
            let clientVersion = Self.clientVersion
            let link = GatewayConnection(url: url, token: token, session: session) {
                ClientHello(
                    client: clientName, version: clientVersion,
                    capabilities: [Capability.surfaceV1], sessionKey: box.value)
            }
            self.gateway = link
            self.httpSession = session
            link.start()
            for await event in link.events {
                if Task.isCancelled { break }
                self.handle(event, endpoint: endpoint, token: token)
            }
        }
    }

    public func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        gateway?.stop()
        gateway = nil
        busy = false
        connection = .idle
    }

    private static var clientName: String {
        #if os(iOS)
        return "aegis-ios"
        #else
        return "aegis-macos"
        #endif
    }

    private static var clientVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    private func handle(_ event: ConnectionEvent, endpoint: Endpoint, token: String) {
        switch event {
        case .state(let state):
            connection = state
            if state == .online {
                refreshVoiceCapabilities(endpoint: endpoint, token: token)
            } else {
                busy = false
                finishStreamingItems()
            }
        case .frame(let frame):
            handle(frame)
        }
    }

    private func handle(_ frame: Inbound) {
        switch frame {
        case .gatewayInfo(let info):
            if !info.assistantName.isEmpty { assistantName = info.assistantName }

        case .streamStart(let start):
            adopt(sessionKey: start.sessionKey)
            busy = true
            append(ChatItem(id: start.requestID, role: .assistant, text: "", streaming: true))

        case .streamDelta(let delta):
            guard let index = items.lastIndex(where: { $0.id == delta.requestID }) else { return }
            items[index].text += delta.delta

        case .streamEnd(let end):
            busy = false
            activity.removeAll { $0.phase != .running }
            if let index = items.lastIndex(where: { $0.id == end.requestID }) {
                if !end.content.isEmpty { items[index].text = end.content }
                items[index].streaming = false
                if items[index].text.isEmpty { items.remove(at: index) }
            } else if !end.content.isEmpty {
                append(ChatItem(role: .assistant, text: end.content))
            }
            speakIfWanted(requestID: end.requestID, reply: end.content)

        case .toolEvent(let event):
            record(event)

        case .commandResponse(let response):
            if !response.response.isEmpty { append(ChatItem(role: .notice, text: response.response)) }

        case .error(let error):
            if error.code == "forbidden", let key = error.sessionKey, key == sessionKey {
                // The session we tried to resume is gone or is not ours
                // (for example after the token changed). Start fresh.
                sessionKey = nil
                UserDefaults.standard.removeObject(forKey: Self.sessionDefaultsKey)
                surface.reset()
                return
            }
            busy = false
            finishStreamingItems()
            append(ChatItem(role: .fault, text: error.message))

        case .surfaceOp(let op):
            apply(op)

        case .system(let text):
            if !text.isEmpty { append(ChatItem(role: .notice, text: text)) }

        case .healthCheck, .unknown:
            break
        }
    }

    private func append(_ item: ChatItem) {
        items.append(item)
        if items.count > Self.maxItems { items.removeFirst(items.count - Self.maxItems) }
    }

    private func finishStreamingItems() {
        for index in items.indices where items[index].streaming {
            items[index].streaming = false
        }
        items.removeAll { $0.role == .assistant && $0.text.isEmpty }
    }

    private func record(_ event: ToolEvent) {
        switch event.eventType {
        case "start":
            activity.append(ToolActivity(id: UUID().uuidString, name: event.toolName, phase: .running))
            if activity.count > 8 { activity.removeFirst(activity.count - 8) }
        case "complete", "error":
            if let index = activity.lastIndex(where: { $0.name == event.toolName && $0.phase == .running }) {
                activity[index].phase = event.eventType == "error" ? .failed : .done
            }
        default:
            break
        }
    }

    // MARK: Session and surface

    private func adopt(sessionKey key: String) {
        guard !key.isEmpty, key != sessionKey else { return }
        sessionKey = key
        UserDefaults.standard.set(key, forKey: Self.sessionDefaultsKey)
        surface.reset()
        requestSurfaceSync(force: true)
    }

    private func apply(_ op: SurfaceOp) {
        if let key = op.sessionKey, !key.isEmpty, let current = sessionKey, key != current {
            return // an op for a session this window is not showing
        }
        var next = surface
        if next.apply(op) == .needsSync {
            requestSurfaceSync(force: false)
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) { surface = next }
    }

    private func requestSurfaceSync(force: Bool) {
        // A burst of out-of-order ops needs one snapshot, not one each.
        guard force || Date().timeIntervalSince(lastSyncRequest) > 1 else { return }
        lastSyncRequest = Date()
        let key = sessionKey
        Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: key)) }
    }

    /// The user activated an `action` node on the canvas or in a widget.
    public func activate(actionID: String, widgetID: String?) {
        guard connection == .online else { return }
        let requestID = "act_\(UUID().uuidString)"
        let key = sessionKey
        Task { [gateway] in
            try? await gateway?.send(SurfaceEventOut(sessionKey: key, requestID: requestID, actionID: actionID, widgetID: widgetID))
        }
    }

    // MARK: Chat

    public func send(_ text: String, spoken: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard connection == .online, let gateway else {
            append(ChatItem(role: .fault, text: "Not connected to the gateway."))
            return
        }
        voice.stopSpeaking()
        let requestID = "req_\(UUID().uuidString)"
        if spoken { spokenRequests.insert(requestID) }
        append(ChatItem(role: .user, text: trimmed))
        let message = ChatMessageOut(sessionKey: sessionKey ?? "", requestID: requestID, text: trimmed)
        Task { [weak self] in
            do {
                try await gateway.send(message)
            } catch {
                self?.append(ChatItem(role: .fault, text: "The message could not be sent."))
            }
        }
    }

    // MARK: Voice

    private func refreshVoiceCapabilities(endpoint: Endpoint, token: String) {
        guard let session = httpSession else { return }
        let api = VoiceAPI(endpoint: endpoint, token: token, session: session)
        Task { [weak self] in
            let capabilities = (try? await api.capabilities()) ?? .none
            self?.voiceCapabilities = capabilities
        }
    }

    private var voiceAPI: VoiceAPI? {
        guard let session = httpSession, let token = Keychain.read(.gatewayToken) else { return nil }
        return VoiceAPI(endpoint: settings.endpoint, token: token, session: session)
    }

    /// Push-to-talk: first call starts listening, second call sends.
    public func toggleListening() {
        if voice.isListening {
            Task { await finishListening() }
            return
        }
        var mode = settings.voice.input
        if mode == .server, !voiceCapabilities.stt {
            mode = .onDevice
            append(ChatItem(role: .notice, text: "The gateway has no speech-to-text configured; listening on this device instead."))
        }
        let chosen = mode
        Task {
            do {
                try await voice.startListening(mode: chosen)
            } catch {
                append(ChatItem(role: .fault, text: error.localizedDescription))
            }
        }
    }

    private func finishListening() async {
        guard let utterance = await voice.stopListening() else { return }
        switch utterance {
        case .text(let text):
            send(text, spoken: true)
        case .audio(let data, let contentType):
            guard let api = voiceAPI else { return }
            do {
                let text = try await api.transcribe(audio: data, contentType: contentType)
                send(text, spoken: true)
            } catch {
                append(ChatItem(role: .fault, text: "Transcription failed: \(error.localizedDescription)"))
            }
        }
    }

    private func speakIfWanted(requestID: String, reply: String) {
        let wasSpoken = spokenRequests.remove(requestID) != nil
        guard !reply.isEmpty, settings.voice.output != .off else { return }
        if settings.voice.speakOnlyVoiceTurns, !wasSpoken { return }

        if settings.voice.output == .server, voiceCapabilities.tts, let api = voiceAPI {
            let text = SpeechText.speakable(reply, maxCharacters: voiceCapabilities.maxTextChars ?? 1200)
            guard !text.isEmpty else { return }
            Task { [weak self] in
                if let audio = try? await api.speak(text: text) {
                    self?.voice.play(audio)
                } else {
                    self?.voice.speakOnDevice(reply) // gateway voice failed; still answer aloud
                }
            }
        } else {
            voice.speakOnDevice(reply)
        }
    }
}
