import AegisDesign
import AegisCore
import SwiftUI

/// What a form is being asked for: the form, and what the button that
/// sends it says.
struct ActionFormAsk: Identifiable {
    let id: String
    let form: ActionForm
    /// The sheet's heading when the form has no title of its own.
    let title: String
    let button: String
    /// Where a long text being written is kept until the gateway answers
    /// (FormDrafts). Nil when nothing would say that it went through.
    var draftKey: String?
    let submit: ([String: String]) -> Void
}

/// The sheet an action's form is filled in on (ActionForm.swift): a wheel
/// for a time, chips for a choice, a field for text, an editor for a text
/// of several lines. The button is off until every field holds something
/// the gateway will take. A long text outlives the sheet: only Cancel
/// throws it away.
struct ActionFormSheet: View {
    let ask: ActionFormAsk

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @FocusState private var focus: String?
    /// The text was sent before and nothing said whether it went through.
    @State private var unanswered = false
    /// Cancel or the send button closed the sheet: nothing more is kept.
    @State private var settled = false

    private var long: Bool { ask.form.isLong }
    private var draftKey: String? { long ? ask.draftKey : nil }

    private func value(_ field: ActionForm.Field) -> Binding<String> {
        Binding(
            get: { values[field.name] ?? field.start },
            set: { values[field.name] = $0 })
    }

    @State private var room: CGFloat = .infinity

    private var filled: [String: String] { ask.form.start.merging(values) { _, typed in typed } }

    var body: some View {
        let ready = ask.form.clean(filled)
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: ask.form.title ?? ask.title)
                .font(Theme.display(15))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(ask.form.fields) { field in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: field.label.capitals)
                                    .font(Theme.mono(10))
                                    .foregroundStyle(Theme.dim)
                                control(field)
                            }
                            .id(field.name)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                // The keyboard covers the end of a long box, and the box
                // does not know: its last line is written out of sight.
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    room = height
                    reveal(scroll)
                }
                .onChange(of: focus) { reveal(scroll) }
            }
            if unanswered {
                Text("This was sent before, and no answer came back. Check whether it went out before you send it again.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                HUDButton(title: "Cancel", tint: Theme.dim, action: cancel)
                    .background(Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
                HUDButton(title: ask.button, prominent: true, enabled: ready != nil, action: submit)
                    // A key needs a real button behind the drawn one. Return
                    // in the address line of a mail must not send it.
                    .background(
                        Button(ask.button, action: submit)
                            .keyboardShortcut(long ? KeyboardShortcut(.return, modifiers: .command) : .defaultAction)
                            .disabled(ready == nil)
                            .opacity(0)
                            .accessibilityHidden(true))
            }
        }
        .padding(20)
        .frame(
            minWidth: 300, idealWidth: long ? 560 : 360, maxWidth: long ? 700 : 460,
            minHeight: long ? Self.longHeight : nil)
        .background(Theme.deep)
        .presentationDetents(long ? [.large] : [.medium, .large])
        .presentationBackground(Theme.deep)
        // Nothing keeps this text: a stray swipe must not lose it.
        .interactiveDismissDisabled(long && ask.draftKey == nil && !values.isEmpty)
        .onAppear(perform: restore)
        .onChange(of: values) {
            guard let draftKey, !settled else { return }
            FormDrafts.shared.keep(filled, for: draftKey)
        }
    }

    /// Brings the whole of a long box that is being written in into view.
    private func reveal(_ scroll: ScrollViewProxy) {
        guard let field = ask.form.fields.first(where: { $0.name == focus }), field.long else { return }
        // Once the keyboard and the box have their new sizes.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { scroll.scrollTo(field.name, anchor: .bottom) }
        }
    }

    private func cancel() {
        settled = true
        if let draftKey { FormDrafts.shared.drop(draftKey) }
        dismiss()
    }

    private func submit() {
        guard !settled, let ready = ask.form.clean(filled) else { return }
        settled = true
        if let draftKey { FormDrafts.shared.submitted(filled, for: draftKey) }
        dismiss()
        ask.submit(ready)
    }

    #if os(macOS)
    private static let longHeight: CGFloat? = 620
    #else
    private static let longHeight: CGFloat? = nil
    #endif

    /// Takes up what was being written here before, for the fields the
    /// form still has.
    private func restore() {
        guard let draftKey, let draft = FormDrafts.shared.draft(draftKey) else { return }
        let names = Set(ask.form.fields.map(\.name))
        values = draft.values.filter { names.contains($0.key) }
        unanswered = draft.unanswered
    }

    @ViewBuilder
    private func control(_ field: ActionForm.Field) -> some View {
        switch field.kind {
        case .time:
            FormTimeField(label: field.label, time: value(field))
        case .choice:
            FormChips(label: field.label, options: field.options, value: value(field))
        case .text where field.long:
            FormLongField(field: field, text: value(field), focus: $focus, room: room)
        case .text:
            TextField("", text: value(field), prompt: Text(verbatim: field.placeholder ?? "").foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(Theme.body(14))
                .foregroundStyle(Theme.text)
                .focused($focus, equals: field.name)
                .modifier(EmailEntry(on: field.email))
                .padding(.horizontal, 10)
                .frame(minHeight: Theme.scaled(36))
                .background {
                    ChamferedRect(cut: 6).fill(Theme.line.opacity(0.18))
                    ChamferedRect(cut: 6).stroke(focus == field.name ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1)
                }
                .accessibilityLabel(field.label)
        }
    }
}

/// A text of several lines, with how much too long it is once it is.
private struct FormLongField: View {
    let field: ActionForm.Field
    @Binding var text: String
    let focus: FocusState<String?>.Binding
    /// How much of the form shows at once: all of the box fits in it.
    let room: CGFloat

    var body: some View {
        let over = text.unicodeScalars.count - ActionForm.maxLongText
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $text)
                .font(Theme.body(14))
                .foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden)
                .focused(focus, equals: field.name)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .frame(height: min(Theme.scaled(240), max(96, room - 28)))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty, let placeholder = field.placeholder {
                        Text(verbatim: placeholder)
                            .font(Theme.body(14))
                            .foregroundStyle(Theme.faint)
                            .padding(.horizontal, 11)
                            .padding(.vertical, Self.placeholderTop)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .background {
                    ChamferedRect(cut: 6).fill(Theme.line.opacity(0.18))
                    ChamferedRect(cut: 6).stroke(focus.wrappedValue == field.name ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1)
                }
                .accessibilityLabel(field.label)
            if over > 0 {
                Text("\(over) characters too long")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.warn)
            }
        }
    }

    /// Where the editor's own first line starts.
    #if os(macOS)
    private static let placeholderTop: CGFloat = 6
    #else
    private static let placeholderTop: CGFloat = 14
    #endif
}

/// Typing e-mail addresses: nothing is corrected or capitalised.
private struct EmailEntry: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .keyboardType(on ? .emailAddress : .default)
            .textInputAutocapitalization(on ? .never : .sentences)
            .autocorrectionDisabled(on)
        #else
        content.autocorrectionDisabled(on)
        #endif
    }
}

/// A time of day as 24-hour HH:MM, picked the way the device shows times.
private struct FormTimeField: View {
    let label: String
    @Binding var time: String

    private var date: Binding<Date> {
        Binding(
            get: {
                let minutes = ActionForm.minutes(time) ?? 720
                return Calendar.current.date(
                    bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { picked in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: picked)
                time = ActionForm.time(minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            })
    }

    var body: some View {
        #if os(iOS)
        DatePicker(label, selection: date, displayedComponents: .hourAndMinute)
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .frame(height: 130)
            .clipped()
            .colorScheme(.dark)
        #else
        DatePicker(label, selection: date, displayedComponents: .hourAndMinute)
            .datePickerStyle(.stepperField)
            .labelsHidden()
            .colorScheme(.dark)
        #endif
    }
}

/// One of a few choices, each a chip; the chosen one is filled in.
private struct FormChips: View {
    let label: String
    let options: [ActionForm.Option]
    @Binding var value: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.scaled(96)), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(options) { option in
                let on = option.value == value
                Button {
                    value = option.value
                } label: {
                    Text(verbatim: option.label)
                        .font(Theme.body(13))
                        .foregroundStyle(on ? Theme.void : Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: Theme.scaled(34))
                        .background {
                            ChamferedRect(cut: 6).fill(on ? Theme.accent : Theme.line.opacity(0.18))
                            ChamferedRect(cut: 6).stroke(on ? Theme.accent : Theme.line, lineWidth: 1)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label): \(option.label)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
