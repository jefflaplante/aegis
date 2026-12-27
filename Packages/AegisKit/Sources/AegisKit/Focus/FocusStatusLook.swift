import AegisDesign
import AegisFocus
import AegisScene
import Foundation
import SwiftUI

/// What the timer's menu bar item shows: a timer while nothing is under
/// way; else the ring and the time left, in the phase's colour.
struct FocusStatusLook: Equatable {
    enum Mark: Equatable {
        case timer
        /// How many of the ring's 60 steps are left: it is drawn again only
        /// when that changes.
        case ring(steps: Int, paused: Bool)
        case done
    }

    var mark: Mark
    /// Empty while idle.
    var title: String
    /// The widest title of this run, which the item is sized for.
    var widest: String
    /// What VoiceOver reads.
    var label: String
    /// Nil: as the menu bar draws its own.
    var tint: Color?

    init(_ timer: FocusTimer, at now: Date) {
        label = FocusText.spoken(timer, at: now)
        guard timer.isActive else {
            mark = .timer
            title = ""
            widest = ""
            tint = nil
            return
        }
        title = FocusText.clock(timer.remaining(at: now))
        widest = String(FocusText.clock(timer.span).map { $0.isNumber ? "0" : $0 })
        tint = timer.tint
        mark = timer.isDone
            ? .done : .ring(steps: Int((timer.fractionLeft(at: now) * 60).rounded(.up)), paused: timer.isPaused)
    }
}

/// Where the timer says that time is up on a Mac.
enum FocusAnswerPlace: Equatable {
    /// Under the timer's item: the panel's top centre goes here.
    case under(CGPoint)
    /// The item is hidden, or the menu bar has no room for it.
    case notification

    /// `item` is the status item's frame on `screen`; `drawn` whether the
    /// system shows it. `barAway`: the whole menu bar is out of sight (a
    /// full-screen space, a locked screen), which says nothing about the
    /// item's room.
    static func find(shown: Bool, item: CGRect?, screen: CGRect?, drawn: Bool, barAway: Bool) -> FocusAnswerPlace {
        guard shown, let item, let screen, item.width > 0, drawn || barAway else { return .notification }
        guard item.midX > screen.minX, item.midX < screen.maxX else { return .notification }
        // With the bar away the item is above the screen: the panel hangs
        // from the screen's top edge.
        return .under(CGPoint(x: item.midX, y: min(item.minY, screen.maxY)))
    }

    /// The panel's frame: under `top`, and inside the screen.
    static func frame(size: CGSize, under top: CGPoint, screen: CGRect, gap: CGFloat = 6) -> CGRect {
        let x = min(max(top.x - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
        return CGRect(x: x, y: top.y - gap - size.height, width: size.width, height: size.height)
    }
}
