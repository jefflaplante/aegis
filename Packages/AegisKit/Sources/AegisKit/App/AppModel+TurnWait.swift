import Accessibility
import AegisCore
import Foundation

/// Why a turn is waiting (`turn.wait.v1`), kept per thread and shown at the
/// turn, under the avatar, on the thread's chip and on the watch.
extension AppModel {
    /// The wait of the thread on screen.
    public var turnWait: TurnWaitIn? { threads.first { $0.id == activeThreadID }?.wait }

    /// Takes a `turn_wait` frame, for the thread being addressed.
    func turnWaits(_ frame: TurnWaitIn) {
        guard !frame.isOver else {
            endTurnWait()
            return
        }
        let before = threads[scopeIndex].wait
        threads[scopeIndex].wait = frame
        let id = frame.requestID ?? ""
        onRequestWaiting?(id, frame.line)
        // Said once per wait: a place that moves up is only shown.
        guard scopeIsActive, before?.requestID != frame.requestID || before?.reason != frame.reason else { return }
        if spokenRequests.contains(id), !voice.isListening, voiceOutput != .off, saidWait != id {
            saidWait = id
            voice.speakOnDevice(frame.spoken)
        } else {
            AccessibilityNotification.Announcement(frame.line).post()
        }
    }

    /// The wait is over, or its turn is (`request` nil: whichever it is).
    func endTurnWait(_ request: String? = nil) {
        guard let wait = threads[scopeIndex].wait, request == nil || wait.requestID == nil || wait.requestID == request else { return }
        threads[scopeIndex].wait = nil
        onRequestWaiting?(wait.requestID ?? "", "")
    }

    /// Any frame that shows the waiting turn going on or ending ends its
    /// wait, should the gateway's own word have been lost.
    func noteTurnWait(_ frame: Inbound) {
        switch frame {
        case .streamDelta(let f): endTurnWait(f.requestID)
        case .streamEnd(let f): endTurnWait(f.requestID)
        case .error(let f): if let id = f.requestID { endTurnWait(id) }
        case .commandResponse(let f):
            if f.command == "steered" || f.command == "dropped", let id = f.requestID { endTurnWait(id) }
        case .sessionInfo(let f): if f.busy == false { endTurnWait() }
        default: break
        }
    }
}
