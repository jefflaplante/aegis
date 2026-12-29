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

/// Where the drawing that shows now has a device.
@MainActor
final class HouseAnchor {
    var find: ((String) -> (at: SIMD2<Float>, size: Float)?)?
}

/// Keeps a card beside a device while the house turns under it.
struct HouseAskPlace<Card: View>: View {
    let anchor: HouseAnchor
    let device: String
    let below: CGFloat
    let moving: Bool
    @ViewBuilder let card: Card

    @State private var size = CGSize(width: 230, height: 110)

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { _ in
                let mark = anchor.find?(device)
                card
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .position(HouseAsk.place(
                        size, beside: mark.map { CGPoint(x: CGFloat($0.at.x), y: CGFloat($0.at.y)) }, across: CGFloat(mark?.size ?? 0),
                        in: geo.size, below: below))
            }
        }
    }
}

/// Takes the question away once it is answered, and when the door moved or
/// went away while it stood.
struct HouseAskWatch: ViewModifier {
    let over: Bool, stands: Bool
    let done: () -> Void, stop: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: over) { _, over in if over { done() } }
            .onChange(of: stands) { _, stands in if !stands { stop() } }
    }
}

struct HouseAskCard: View {
    let ask: HouseAsk
    let face: HouseAsk.Face
    let prompt: EntityPrompt?
    let yes: () -> Void
    let no: () -> Void

    /// Asleep for a moment, as every confirmation: the rest of a double tap
    /// answers nothing.
    @State private var armed = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch face {
            case .question(let ready):
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: ask.question).font(Theme.body(15)).fontWeight(.semibold).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    // Which device it is, whatever it is called.
                    Text(verbatim: ask.device).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(prompt?.text ?? ask.question)
                .accessibilityFocused($focused)
                HStack(spacing: 8) {
                    HUDButton(title: "Cancel", tint: Theme.dim, action: no).fixedSize()
                    HUDButton(title: ask.verb, tint: Theme.warn, prominent: true, enabled: ready && armed, action: yes).fixedSize()
                }
                .task(id: ready ? prompt?.id ?? "here" : nil) {
                    armed = false
                    guard ready else { return }
                    try? await Task.sleep(nanoseconds: UInt64(EntityCommandQueue.promptArmDelay * 1_000_000_000))
                    if !Task.isCancelled { armed = true }
                }
            case .sending:
                Text("Sending\u{2026}").font(Theme.body(14)).foregroundStyle(Theme.dim)
            case .said(let text, let good):
                Text(verbatim: text).font(Theme.body(14)).fontWeight(.semibold).foregroundStyle(good ? Theme.ok : Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            case .over:
                EmptyView()
            }
        }
        .frame(maxWidth: 260, alignment: .leading)
        .padding(12)
        .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.96)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.warn, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
        // Between its buttons it takes the tap, and does nothing.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .onAppear { focused = true }
    }
}
