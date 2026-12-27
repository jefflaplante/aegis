import AegisDesign
import AegisCore
import SwiftUI

/// The drafts of the boards with a compose field, kept on this device
/// while the app runs: what the owner typed is still there when the tile
/// is scrolled away and back. A draft is dropped when the plugin's own
/// changes (`rev`).
@MainActor
final class FlapDrafts {
    struct Draft: Equatable {
        var text: String
        var align: FlapAlign
        /// The plugin's revision this draft started from.
        var rev: Int
    }

    public static let shared = FlapDrafts()
    private var drafts: [String: Draft] = [:]

    func draft(_ key: String) -> Draft? { drafts[key] }
    func keep(_ draft: Draft, for key: String) { drafts[key] = draft }
}

/// What a board's compose field does in the demo, where there is no
/// gateway: given the action, the board as laid out, what was typed and
/// what the action's form was filled with.
public struct SceneBoardDemo {
    var run: (String, [Int], String, [String: String]) -> Void

    public init(run: @escaping (String, [Int], String, [String: String]) -> Void) {
        self.run = run
    }
}

private struct SceneBoardDemoKey: EnvironmentKey {
    static let defaultValue: SceneBoardDemo? = nil
}

extension EnvironmentValues {
    public var sceneBoardDemo: SceneBoardDemo? {
        get { self[SceneBoardDemoKey.self] }
        set { self[SceneBoardDemoKey.self] = newValue }
    }
}

/// A board with a field to write on it (FlapCompose.swift). The board is
/// laid out again from what the field holds as it changes, and flips to
/// it. The count and "too long" are this device's reading of the plugin's
/// rules; the plugin lays the message out itself when a button sends it,
/// and its refusal is shown under the field.
struct FlapComposeView: View {
    let spec: FlapBoardSpec
    let compose: FlapComposeSpec
    let nodeID: String

    @Environment(\.sceneActionsEnabled) private var enabled
    @Environment(\.sceneAction) private var scene
    @Environment(\.sceneListLive) private var live
    @Environment(\.sceneBoardDemo) private var demo

    @State private var text = ""
    @State private var align = FlapAlign.left
    @State private var loaded = false
    @State private var asking: FlapComposeSpec.Action?
    @State private var form: ActionFormAsk?
    @FocusState private var focused: Bool

    private var key: String { "\(scene?.widgetID ?? "")/\(nodeID)" }

    /// Takes the plugin's draft, or this device's while it is of the same
    /// revision.
    private func load() {
        if let kept = FlapDrafts.shared.draft(key), kept.rev == compose.rev {
            text = kept.text
            align = kept.align
        } else {
            text = compose.text
            align = compose.align
        }
        loaded = true
    }

    private func keep() {
        guard loaded else { return }
        FlapDrafts.shared.keep(.init(text: text, align: align, rev: compose.rev), for: key)
    }

    var body: some View {
        let layout = FlapWrap.layOut(text, rows: spec.rows, cols: spec.cols, align: align)
        // Untouched, the board is the plugin's own drawing of its draft.
        let untouched = !loaded || (text == compose.text && align == compose.align)
        var board = spec
        if !untouched { board.cells = layout.cells.flatMap { $0 } }
        let state = live?.states(nodeID)[ListInput.composeItemID]
        let sending = live?.boardSending(nodeID) ?? state?.pending
        let cleaned = FlapComposeSpec.clean(text)
        let tooLong = !layout.fits
        let canAct = enabled && sending == nil && (live != nil || demo != nil)

        return VStack(alignment: .leading, spacing: 10) {
            FlapBoardLive(spec: board)
            field
            keys(layout: layout, tooLong: tooLong)
            if tooLong {
                note("Too long: \(layout.lines) lines, the board has \(spec.rows)", tint: Theme.warn)
            } else if text.count > ListInput.maxLength {
                note("Too long: \(text.count) characters of \(ListInput.maxLength)", tint: Theme.warn)
            } else if sending != nil {
                note("Sending", tint: Theme.faint)
            } else if state?.failed != nil {
                note(state?.reason ?? "It did not go through", tint: Theme.warn)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.scaled(130)), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(compose.actions) { action in
                    let ready = canAct && !action.unusable && (!action.usesText || (cleaned != nil && !tooLong))
                    HUDButton(
                        title: action.label, tint: action.primary ? Theme.accent : Theme.dim, prominent: action.primary,
                        enabled: ready
                    ) { press(action) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // A filled button looks the same switched off, so it is dimmed.
                    .opacity(sending == action.id ? 0.55 : (action.primary && !ready ? 0.35 : 1))
                }
            }
        }
        .onAppear { if !loaded { load() } }
        .onChange(of: compose.rev) { _, _ in
            // The plugin replaced its draft: this device's goes.
            text = compose.text
            align = compose.align
            keep()
        }
        .onChange(of: text) { _, _ in keep() }
        .onChange(of: align) { _, _ in keep() }
        .decision(question)
        .sheet(item: $form) { ActionFormSheet(ask: $0) }
    }

    private var field: some View {
        TextField(compose.placeholder ?? "Write a message", text: $text, axis: .vertical)
            .lineLimit(1...max(spec.rows, 2))
            .textFieldStyle(.plain)
            .font(Theme.mono(14))
            .foregroundStyle(Theme.text)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.characters)
            #endif
            .focused($focused)
            .disabled(!enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: Theme.scaled(36))
            .background {
                ChamferedRect(cut: 6).fill(Theme.line.opacity(0.18))
                ChamferedRect(cut: 6).stroke(focused ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1)
            }
            .accessibilityLabel(compose.placeholder ?? "Message")
    }

    /// The color and heart keys, Left and Center, and the count.
    private func keys(layout: FlapLayout, tooLong: Bool) -> some View {
        let side = Theme.scaled(20)
        return HStack(spacing: 5) {
            ForEach(FlapComposeSpec.colorKeys, id: \.code) { color in
                Button {
                    insert(color.escape)
                } label: {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(FlapCode.Fill(rawValue: color.code).map(FlapPaint.fill) ?? FlapPaint.ink)
                        .frame(width: side, height: side)
                        .overlay { RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(color.name) flap")
            }
            Button {
                insert(FlapComposeSpec.heartKey)
            } label: {
                Image(systemName: "heart.fill")
                    .font(.system(size: Theme.scaled(12)))
                    .foregroundStyle(FlapPaint.heart)
                    .frame(width: side, height: side)
                    .background { RoundedRectangle(cornerRadius: 3).fill(FlapPaint.flap) }
                    .overlay { RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Heart")
            Spacer(minLength: 4)
            alignKey(.left, symbol: "text.alignleft", name: "Left")
            alignKey(.center, symbol: "text.aligncenter", name: "Center")
            Text(verbatim: "\(layout.used) of \(layout.capacity)")
                .font(Theme.mono(11))
                .foregroundStyle(tooLong || layout.used > layout.capacity ? Theme.warn : Theme.faint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityLabel("\(layout.used) of \(layout.capacity) flaps used")
        }
        .disabled(!enabled)
    }

    private func alignKey(_ value: FlapAlign, symbol: String, name: String) -> some View {
        let on = align == value
        let side = Theme.scaled(20)
        return Button {
            align = value
        } label: {
            Image(systemName: symbol)
                .font(.system(size: Theme.scaled(11), weight: .semibold))
                .foregroundStyle(on ? Theme.void : Theme.dim)
                .frame(width: side + 4, height: side)
                .background { RoundedRectangle(cornerRadius: 3).fill(on ? Theme.accent : Theme.line.opacity(0.25)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A key's escape code goes at the end of what is typed.
    private func insert(_ escape: String) {
        text += escape
    }

    private func note(_ value: String, tint: Color) -> some View {
        Text(verbatim: value)
            .font(Theme.body(11))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }

    // MARK: Actions

    private func press(_ action: FlapComposeSpec.Action) {
        if action.confirm != nil {
            asking = action
        } else {
            proceed(action)
        }
    }

    /// Past its question: an action with a form asks for it, the others go.
    private func proceed(_ action: FlapComposeSpec.Action) {
        if let fields = action.form {
            form = ActionFormAsk(
                id: "\(key)/\(action.id)", form: fields, title: action.label,
                button: fields.submit ?? action.label
            ) { values in send(action, form: values) }
        } else {
            send(action, form: nil)
        }
    }

    private func send(_ action: FlapComposeSpec.Action, form: [String: String]?) {
        let cleaned = FlapComposeSpec.clean(text)
        if action.usesText, cleaned == nil { return }
        // The field gives up the keyboard: a focused field is kept on
        // screen by the page, which then moves under the next tap.
        focused = false
        if let live {
            _ = live.board(nodeID, action, action.usesText ? cleaned : nil, align, form)
        } else if let demo {
            let layout = FlapWrap.layOut(text, rows: spec.rows, cols: spec.cols, align: align)
            demo.run(action.id, layout.cells.flatMap { $0 }, cleaned ?? "", form ?? [:])
            if !action.usesText || action.primary { text = "" }
        }
    }

    private var question: Decision? {
        guard let action = asking, let confirm = action.confirm else { return nil }
        return Decision(
            id: "board:\(key)/\(action.id)", label: action.label, title: confirm, confirmTitle: action.label,
            confirm: { _ in
                asking = nil
                proceed(action)
            },
            cancel: { asking = nil })
    }
}
