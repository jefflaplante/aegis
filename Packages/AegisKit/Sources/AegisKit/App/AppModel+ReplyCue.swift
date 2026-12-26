import AegisCore
import AVFoundation
import AegisScene
import Foundation

/// The window's edge lighting up once for a reply.
public struct ReplyFlash: Equatable, Sendable {
    public let id = UUID()
    public var kind: ReplyCue.Kind
}

/// Telling the user a reply has arrived: a sound, the window's edge
/// lighting up, and on the Mac the menu bar conversation opening when the
/// window is not where the user can see it. A reply that ends by asking
/// something is marked differently from one that only says something.
extension AppModel {
    func replyArrived(_ text: String, awaitingUser: Bool?, threadID: String, spoken: Bool) {
        guard !demoMode else { return }
        let kind = ReplyCue.kind(of: text, awaitingUser: awaitingUser)
        let cues = settings.replies

        // Not over the user's own voice, and not when the reply itself is
        // about to be read out.
        if cues.sound, !spoken, !voice.isListening, !voice.isSpeaking { playCue(kind) }

        #if os(macOS)
        // Reading it in the menu bar conversation counts as seeing it.
        if MenuBarController.shared.conversationOpen { return }
        if !MenuBarController.shared.mainWindowInView {
            replyWaiting = kind
            if cues.openMenuBar, !kiosk {
                // After this frame is dealt with, not in the middle of it.
                Task { @MainActor [weak self] in
                    guard let self, self.replyWaiting != nil else { return }
                    // The popover shows the thread on screen: make that the
                    // one that was answered. Nothing is in view to disturb.
                    if threadID != self.activeThreadID { self.selectThread(threadID) }
                    MenuBarController.shared.showReply()
                }
            }
            return
        }
        #endif
        // In view. On a phone or tablet the app is always the one in front
        // when a reply is handled here.
        if cues.flash { showFlash(kind) }
    }

    /// Lights the edge, then lets go of it, so a window opened later does
    /// not replay an old reply's flash.
    private func showFlash(_ kind: ReplyCue.Kind) {
        let flash = ReplyFlash(kind: kind)
        replyFlash = flash
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self?.replyFlash == flash { self?.replyFlash = nil }
        }
    }

    private func playCue(_ kind: ReplyCue.Kind) {
        guard let player = try? AVAudioPlayer(data: ReplyCue.wav(for: kind)) else { return }
        // Kept until the next one, or it would stop as it starts.
        cuePlayer = player
        player.play()
    }

    /// The window is in front of the user again: nothing is waiting.
    public func replySeen() {
        if replyWaiting != nil { replyWaiting = nil }
    }
}
