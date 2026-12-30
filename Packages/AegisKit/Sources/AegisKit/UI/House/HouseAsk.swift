import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
import simd

/// A door in the house is asked about beside its icon: the first tap says
/// what would happen, the second does it. The gateway's own confirmation
/// (its token, its rules) is what the second tap answers; only for a cover
/// it would move at once does the app ask by itself.
struct HouseAsk: Equatable {
    var device: String
    /// The gateway's name for it, not the one it was given in the house.
    var name: String
    var command: EntityCommand
    /// The gateway would not ask.
    var local: Bool
    var sent = false
    /// What was said once it was done, while the camera's picture stays.
    var held: String?

    /// It was sent, and not done.
    var refused = false

    /// The answer comes before the door's new state: how long to wait for it.
    static let settling: TimeInterval = 6
    /// How long one can watch the door after it was unlocked.
    static let watching: TimeInterval = 15

    /// Overhead doors, doors behind a reader, and locks.
    static func takes(_ d: HouseDevice) -> Bool { d.isGarage || d.isDoor || d.domain == "lock" }

    struct Refusal: Error, Equatable { var text: String }

    static func about(_ d: HouseDevice, reported: EntityState?) -> Result<HouseAsk, Refusal> {
        guard d.live, let state = reported, state.available else {
            return .failure(Refusal(text: "\(d.name) is unavailable. Nothing was sent."))
        }
        guard state.controllable else {
            return .failure(Refusal(text: "The gateway does not allow \(d.name) to be controlled."))
        }
        guard let command = command(for: state) else {
            let moving = ["opening", "closing"].contains(state.state)
            return .failure(Refusal(text: moving
                ? "\(d.name) is \(state.state)." : "Nobody knows whether \(d.name) is open. Nothing was sent."))
        }
        return .success(HouseAsk(
            device: d.id, name: state.name.isEmpty ? d.id : state.name, command: command,
            local: state.tier == .direct && command.action != "unlock"))
    }

    /// What a tap would do now. Nil: nothing, as its state is not known or
    /// it is on its way and cannot be stopped.
    static func command(for state: EntityState) -> EntityCommand? {
        guard state.available, state.controllable else { return nil }
        if state.domain == "button" { return state.has(.unlock) ? EntityCommand(action: "unlock") : nil }
        // Where nobody knows, the one thing to want of a lock is to get in.
        if state.domain == "lock" { return state.state == "unknown" ? EntityCommand(action: "unlock") : EntityControl.lockCommand(state) }
        switch state.state {
        case "open": return EntityCommand(action: "close")
        case "closed": return EntityCommand(action: "open")
        case "opening", "closing": return state.has(.stop) ? EntityCommand(action: "stop") : nil
        default: return nil
        }
    }

    /// Whether the question still fits the door. Once answered, it moves
    /// because of it.
    func stands(_ state: EntityState?) -> Bool { sent || state.flatMap(Self.command) == command }

    /// Said once the door did it, for those that answer with their state
    /// alone. Nil: it did not.
    func done(_ state: EntityState?) -> String? {
        guard sent, let state, state.available, Self.command(for: state) != command else { return nil }
        let words = EntityControl.readout(state)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// What becomes of a card with a picture once its door was answered.
    enum After: Equatable { case nothing, waits, said(String) }

    func after(_ face: Face, _ state: EntityState?) -> After {
        guard sent, held == nil else { return .nothing }
        switch face {
        case .said(let text, true): return .said(text)
        case .over where !refused: return done(state).map(After.said) ?? .waits
        default: return .nothing
        }
    }

    enum Face: Equatable {
        /// `ready` false: the gateway has not asked yet.
        case question(ready: Bool)
        case sending
        case said(String, good: Bool)
        case over
    }

    /// The gateway's question about this very command.
    func prompt(in queue: EntityCommandQueue) -> EntityPrompt? {
        queue.prompt.flatMap { $0.entity == device && $0.command == command && $0.needs == .confirm ? $0 : nil }
    }

    func face(_ queue: EntityCommandQueue, notice: EntityNotice?) -> Face {
        if local, !sent { return .question(ready: true) }
        if prompt(in: queue) != nil { return .question(ready: true) }
        if queue.isAwaitingAnswer(device) { return sent ? .sending : .question(ready: false) }
        if let notice { return .said(notice.text, good: notice.isAcknowledgement) }
        if let held { return .said(held, good: true) }
        return .over
    }

    var verb: String { EntityControl.verb(command.action) }
    var question: String { "\(verb) \(name)?" }

    /// The middle of a card beside an icon: to its right or left, else over
    /// or under it; inside the view, and never on the icon, where a second
    /// tap may still come.
    static func place(_ card: CGSize, beside at: CGPoint?, across: CGFloat, in view: CGSize, below: CGFloat) -> CGPoint {
        let edge: CGFloat = 10, w = card.width / 2, h = card.height / 2, bottom = max(card.height + 2 * edge, view.height - below - edge)
        func inside(_ p: CGPoint) -> CGPoint {
            CGPoint(x: max(edge + w, min(view.width - edge - w, p.x)), y: max(edge + h, min(bottom - h, p.y)))
        }
        guard let at, at.x > -across, at.x < view.width + across, at.y > -across, at.y < view.height + across else {
            return inside(CGPoint(x: view.width / 2, y: bottom))
        }
        let away = across / 2 + 12
        if at.x + away + card.width + edge <= view.width { return inside(CGPoint(x: at.x + away + w, y: at.y)) }
        if at.x - away - card.width - edge >= 0 { return inside(CGPoint(x: at.x - away - w, y: at.y)) }
        let under = at.y + away + card.height <= bottom
        return inside(CGPoint(x: at.x, y: under ? at.y + away + h : at.y - away - h))
    }
}

enum HouseAskMetrics {
    static let padding: CGFloat = 12
    /// The words' least room under a picture, however narrow that is.
    static let width: CGFloat = 264
}

/// Where the drawing that shows now has a device.
@MainActor
final class HouseAnchor {
    var find: ((String) -> (at: SIMD2<Float>, size: Float)?)?
}

/// Keeps a card beside a device while the house turns under it.
/// Follows the shape of a camera's picture: that of the live one, which says
/// it once it plays, else of the last still.
struct HouseAskShape<Content: View>: View {
    @ObservedObject var shot: CameraShot
    @ViewBuilder let content: (_ shape: Double, _ live: @escaping (Double) -> Void) -> Content
    @State private var live: Double?

    var body: some View {
        content(live ?? shot.shape.map { Double($0) } ?? CameraFrameShape.standard) { live = $0 }
    }
}

struct HouseAskPlace<Card: View>: View {
    let anchor: HouseAnchor
    let device: String
    let below: CGFloat
    let moving: Bool
    /// The shape of the picture that goes with the question, if one does.
    var shape: Double?
    @ViewBuilder let card: (CGSize?) -> Card

    @State private var size = CGSize(width: 230, height: 110)
    @State private var picture: CGSize?
    /// How high all but the picture is, once it is known.
    @State private var words = HouseDoorCamera.words

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { _ in
                let mark = anchor.find?(device)
                card(picture)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { now in
                        size = now
                        // Long names, or large letters: the picture makes room.
                        if let picture, now.height - picture.height > words + 0.5 {
                            words = now.height - picture.height
                            fit(geo.size)
                        }
                    }
                    .position(HouseAsk.place(
                        size, beside: mark.map { CGPoint(x: CGFloat($0.at.x), y: CGFloat($0.at.y)) }, across: CGFloat(mark?.size ?? 0),
                        in: geo.size, below: below))
            }
            .onChange(of: geo.size, initial: true) { _, view in fit(view) }
            // A camera's first picture comes after the question.
            .onChange(of: shape) { fit(geo.size) }
            // The drawing takes its new size after the view: once more, before
            // the button wakes. Then the card keeps its size while the house
            // turns.
            .task(id: "\(geo.size) \(shape ?? 0)") {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { fit(geo.size) }
            }
        }
    }

    private func fit(_ view: CGSize) {
        guard let shape else { return }
        let mark = anchor.find?(device)
        picture = HouseDoorCamera.size(
            shape: shape, in: view, beside: mark.map { CGPoint(x: CGFloat($0.at.x), y: CGFloat($0.at.y)) }, across: CGFloat(mark?.size ?? 0), below: below, words: words)
    }
}

/// Takes the question away once it is answered, and when the door moved or
/// went away while it stood.
struct HouseAskWatch: ViewModifier {
    let over: Bool, stands: Bool
    /// What was said, for as long as the picture is to stay.
    var after = HouseAsk.After.nothing, held = false
    var hold: (String) -> Void = { _ in }
    var refused = false, refuse: () -> Void = {}
    let done: () -> Void, stop: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: over) { _, over in if over { done() } }
            .onChange(of: stands) { _, stands in if !stands { stop() } }
            .onChange(of: refused) { _, refused in if refused { refuse() } }
            .onChange(of: after) { _, after in if case .said(let text) = after { hold(text) } }
            .task(id: after) {
                guard after == .waits else { return }
                try? await Task.sleep(nanoseconds: UInt64(HouseAsk.settling * 1_000_000_000))
                if !Task.isCancelled { done() }
            }
            .task(id: held) {
                guard held else { return }
                try? await Task.sleep(nanoseconds: UInt64(HouseAsk.watching * 1_000_000_000))
                if !Task.isCancelled { done() }
            }
    }
}

/// As wide as its words, up to a limit (under a picture always that), and
/// then as high as they are once they wrap at that width. (A `maxWidth`
/// under a `fixedSize` keeps the height of the unwrapped words.)
private struct HouseAskWidth: ViewModifier {
    let widest: CGFloat, fixed: Bool

    func body(content: Content) -> some View { Snug(widest: widest, fixed: fixed) { content } }

    private struct Snug: Layout {
        let widest: CGFloat, fixed: Bool

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let all = subviews.first else { return .zero }
            let width = fixed ? widest : min(widest, all.sizeThatFits(.unspecified).width)
            let size = all.sizeThatFits(.init(width: width, height: nil))
            return CGSize(width: max(width, size.width), height: size.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
        }
    }
}

struct HouseAskCard<Picture: View>: View {
    let ask: HouseAsk
    let face: HouseAsk.Face
    let prompt: EntityPrompt?
    let yes: () -> Void
    let no: () -> Void
    /// The camera's picture and its size; the question never waits for it.
    var size: CGSize?
    /// The door as it is now.
    var look: HouseShow.Look?
    @ViewBuilder let picture: Picture

    /// Asleep for a moment, as every confirmation: the rest of a double tap
    /// answers nothing.
    @State private var armed = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let size, face != .over {
                picture.frame(width: size.width, height: size.height).frame(maxWidth: .infinity)
            }
            switch face {
            case .question(let ready):
                HStack(alignment: .top, spacing: 8) {
                    badge
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: ask.question).font(Theme.body(15)).fontWeight(.semibold).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        // Which device it is, whatever it is called.
                        Text(verbatim: ask.device).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(prompt?.text ?? ask.question)
                .accessibilityFocused($focused)
                HStack(spacing: 8) {
                    HUDButton(title: "Cancel", tint: Theme.dim, action: no).fixedSize()
                    HUDButton(title: ask.verb, tint: Theme.warn, prominent: true, enabled: ready && armed, action: yes).fixedSize()
                }
                // Again when the picture takes another size: the button moved.
                .task(id: ready ? "\(prompt?.id ?? "here") \(size.map { "\($0)" } ?? "")" : nil) {
                    armed = false
                    guard ready else { return }
                    try? await Task.sleep(nanoseconds: UInt64(EntityCommandQueue.promptArmDelay * 1_000_000_000))
                    if !Task.isCancelled { armed = true }
                }
            case .sending:
                Text("Sending\u{2026}").font(Theme.body(14)).foregroundStyle(Theme.dim)
            case .said(let text, let good):
                HStack(spacing: 8) {
                    badge
                    Text(verbatim: text).font(Theme.body(14)).fontWeight(.semibold).foregroundStyle(good ? Theme.ok : Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                    if size != nil {
                        Spacer(minLength: 0)
                        HUDButton(title: "Close", tint: Theme.dim, action: no).fixedSize()
                    }
                }
            case .over:
                EmptyView()
            }
        }
        .modifier(HouseAskWidth(widest: size.map { max(HouseAskMetrics.width, $0.width) } ?? 260, fixed: size != nil))
        .padding(HouseAskMetrics.padding)
        .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.96)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.warn, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
        // Between its buttons it takes the tap, and does nothing.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .onAppear { focused = true }
    }

    @ViewBuilder private var badge: some View {
        if let look { HouseBadge(look: look, size: 26).accessibilityHidden(true) }
    }
}
