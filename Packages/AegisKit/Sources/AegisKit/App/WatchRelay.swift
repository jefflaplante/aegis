#if os(iOS)
import AegisCore
import Foundation
import UIKit
import WatchConnectivity

/// The iPhone half of the watch app. The watch records a question and
/// hands it over; this relay transcribes it, asks the gateway through the
/// app's existing connection (and tailnet) in the Main thread, and streams
/// the reply back.
///
/// The watch can wake this app in the background, but iOS only grants a
/// short run there, so a long agent turn may be cut off unless the iPhone
/// app is open or was used recently.
@MainActor
public final class WatchRelay: NSObject {
    public static let shared = WatchRelay()

    private weak var model: AppModel?
    private var active: Set<String> = []
    private var lastProgress: [String: Date] = [:]
    private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]

    public func attach(_ model: AppModel) {
        self.model = model
        model.onReplyProgress = { [weak self] id, text, final in
            self?.forward(id: id, text: text, final: final)
        }
        model.onTurnError = { [weak self] message in
            self?.failAll(message)
        }
        // One question's end: stopped, dropped, or lost with the
        // connection (AppModel+LiveState).
        model.onRequestFailed = { [weak self] id, message in
            guard let self, self.active.contains(id) else { return }
            self.finish(id, event: .failed(id: id, message: message))
        }
        model.onRequestWaiting = { [weak self] id, text in
            guard let self, self.active.contains(id) else { return }
            self.send(.waiting(id: id, text: text))
        }
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    // MARK: Incoming

    fileprivate func handle(_ request: WatchRequest) {
        switch request {
        case .hello:
            sendState()
            // The watch says hello as it hands over a recording: stay up
            // for it, since the message alone buys only a moment.
            holdAwake()
        case .ask(let id, let text):
            Task { await ask(id: id, text: text) }
        case .cameras:
            Task { await sendCameras() }
        case .snapshot(let camera):
            Task { await sendSnapshot(camera) }
        }
    }

    // MARK: Cameras

    // The watch shows a camera's picture, never its stream: the iPhone
    // asks the gateway and passes a small copy on.

    private func sendCameras() async {
        guard let model, await model.ensureOnline(timeout: 25) else {
            send(.cameras(list: [], reason: "The iPhone could not reach the gateway."))
            return
        }
        switch await model.cameraList() {
        case .success(let list):
            send(.cameras(list: list.map { WatchCamera(id: $0.id, name: $0.name, online: $0.online) }, reason: nil))
        case .failure(let failure):
            send(.cameras(list: [], reason: failure.message))
        }
    }

    private func sendSnapshot(_ camera: String) async {
        guard let model, await model.ensureOnline(timeout: 25) else {
            send(.snapshotFailed(camera: camera, message: "The iPhone could not reach the gateway."))
            return
        }
        switch await model.cameraSnapshot(camera) {
        case .success(let data):
            if let small = CameraThumbnail.jpeg(from: data, maxPixel: WatchLink.snapshotPixels, byteLimit: WatchLink.snapshotByteLimit) {
                send(.snapshot(camera: camera, jpeg: small))
            } else {
                send(.snapshotFailed(camera: camera, message: "The picture could not be read."))
            }
        case .failure(let failure):
            send(.snapshotFailed(camera: camera, message: failure.message))
        }
    }

    fileprivate func handleRecording(id: String, at url: URL) {
        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            beginBackground(id)
            guard let model else {
                finish(id, event: .failed(id: id, message: "Aegis is not ready on the iPhone."))
                return
            }
            do {
                let text = try await model.transcribe(fileAt: url)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    finish(id, event: .failed(id: id, message: "I didn't catch that."))
                    return
                }
                send(.heard(id: id, text: trimmed))
                await ask(id: id, text: trimmed)
            } catch {
                finish(id, event: .failed(id: id, message: error.localizedDescription))
            }
        }
    }

    private func ask(id: String, text: String) async {
        beginBackground(id)
        guard let model else {
            finish(id, event: .failed(id: id, message: "Aegis is not ready on the iPhone."))
            return
        }
        guard await model.ensureOnline(timeout: 25) else {
            finish(id, event: .failed(id: id, message: "The iPhone could not reach the gateway."))
            return
        }
        active.insert(id)
        // Always Main, never the thread on the iPhone's screen: that may
        // be one opened from another device, and the watch shows no
        // threads (owner decision 4).
        if !model.sendInMain(text, requestID: id) {
            finish(id, event: .failed(id: id, message: "The iPhone could not send the message."))
        }
    }

    // MARK: Outgoing

    private func forward(id: String, text: String, final: Bool) {
        guard active.contains(id) else { return }
        if final {
            finish(id, event: .reply(id: id, text: text, final: true))
            return
        }
        // Progress is cumulative, so a few updates a second is plenty.
        let now = Date()
        if let last = lastProgress[id], now.timeIntervalSince(last) < 0.4 { return }
        lastProgress[id] = now
        send(.reply(id: id, text: text, final: false))
    }

    private func failAll(_ message: String) {
        for id in active {
            finish(id, event: .failed(id: id, message: message))
        }
    }

    private func finish(_ id: String, event: WatchEvent) {
        send(event)
        active.remove(id)
        lastProgress[id] = nil
        if let task = backgroundTasks.removeValue(forKey: id) {
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func sendState() {
        guard let model else { return }
        send(.state(assistantName: model.assistantName, online: model.connection == .online))
    }

    private func send(_ event: WatchEvent) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable,
              let data = WatchLink.encode(event) else { return }
        session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
    }

    /// Keeps the app running in the background long enough for a file
    /// transfer the watch just started to arrive.
    private func holdAwake() {
        let id = "wake"
        guard backgroundTasks[id] == nil else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "aegis.watch.wake") { [weak self] in
            Task { @MainActor in self?.endHold(id) }
        }
        backgroundTasks[id] = task
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            self?.endHold(id)
        }
    }

    private func endHold(_ id: String) {
        if let task = backgroundTasks.removeValue(forKey: id) {
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func beginBackground(_ id: String) {
        guard backgroundTasks[id] == nil else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "aegis.watch.\(id)") { [weak self] in
            Task { @MainActor in
                self?.finish(id, event: .failed(id: id, message: "The iPhone ran out of background time. Open Aegis on the iPhone and ask again."))
            }
        }
        backgroundTasks[id] = task
    }
}

extension WatchRelay: WCSessionDelegate {
    public nonisolated func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?
    ) {
    }

    public nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    public nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // The user switched watches; start a session with the new one.
        session.activate()
    }

    public nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let request = WatchLink.decodeRequest(messageData) else { return }
        Task { @MainActor in WatchRelay.shared.handle(request) }
    }

    public nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The system deletes the file when this method returns, so move it
        // before doing anything asynchronous.
        guard let id = file.metadata?[WatchLink.requestIDKey] as? String else { return }
        let kept = FileManager.default.temporaryDirectory
            .appendingPathComponent("aegis-watch-\(UUID().uuidString).m4a")
        do {
            try FileManager.default.moveItem(at: file.fileURL, to: kept)
        } catch {
            return
        }
        Task { @MainActor in WatchRelay.shared.handleRecording(id: id, at: kept) }
    }
}
#endif
