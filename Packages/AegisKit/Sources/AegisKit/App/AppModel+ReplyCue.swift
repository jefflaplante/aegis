import AegisCore
import AVFoundation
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
    func replyArrived(_ text: String, threadID: String, spoken: Bool) {
        guard !demoMode else { return }
        let kind = ReplyCue.kind(of: text)
        let cues = settings.replies

        // Not over the user's own voice, and not when the reply itself is
        // about to be read out.
        if cues.sound, !spoken, !voice.isListening, !voice.isSpeaking { playCue(kind) }

        #if os(macOS)
        let inView = MenuBarController.shared.mainWindowInView
        #else
        let inView = true
        #endif
        if inView {
            if cues.flash { replyFlash = ReplyFlash(kind: kind) }
            return
        }
        replyWaiting = kind
        #if os(macOS)
        if cues.openMenuBar, !kiosk {
            // The popover shows the thread on screen: make that the one
            // that was answered. Nothing is in view to be disturbed.
            if threadID != activeThreadID { selectThread(threadID) }
            MenuBarController.shared.showReply()
        }
        #endif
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
