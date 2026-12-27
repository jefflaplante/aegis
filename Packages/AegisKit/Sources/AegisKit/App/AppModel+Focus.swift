import AegisCore
import Foundation
#if os(iOS)
import UIKit
#endif

// Where the shared focus timer (FocusSync) meets the gateway connection.
extension AppModel {
    /// After `gateway_info`: whether this connection shares the timer.
    func focusConnected() {
        guard !demoMode, let gateway else { return }
        // gateway_info can come again on one connection.
        let link = ObjectIdentifier(gateway)
        guard link != focusConnection else { return }
        focusConnection = link
        let sync = FocusSync.shared
        guard helloBox.focus else {
            sync.disconnected(offered: false)
            return
        }
        sync.connected { frame in Task { try? await gateway.send(frame) } }
    }

    func focusWentOffline() {
        guard focusConnection != nil else { return }
        focusConnection = nil
        FocusSync.shared.disconnected(offered: true)
    }

    /// Never lines in a transcript.
    func focusTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .focusState(let state): FocusSync.shared.received(state)
        case .focusResult(let result): FocusSync.shared.answered(result)
        default: return false
        }
        return true
    }
}
