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
    let submit: ([String: String]) -> Void
}

/// The sheet an action's form is filled in on (ActionForm.swift): a wheel
/// for a time, chips for a choice, a field for text. The button is off
/// until every field holds something the gateway will take.
struct ActionFormSheet: View {
    let ask: ActionFormAsk

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @FocusState private var focus: String?

    private func value(_ field: ActionForm.Field) -> Binding<String> {
        Binding(
            get: { values[field.name] ?? field.start },
            set: { values[field.name] = $0 })
    }

    private var filled: [String: String] { ask.form.start.merging(values) { _, typed in typed } }

    var body: some View {
        let ready = ask.form.clean(filled)
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: ask.form.title ?? ask.title)
                .font(Theme.display(15))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(ask.form.fields) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: field.label.capitals)
                                .font(Theme.mono(10))
                                .foregroundStyle(Theme.dim)
                            control(field)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                HUDButton(title: "Cancel", tint: Theme.dim) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                HUDButton(title: ask.button, prominent: true, enabled: ready != nil) {
                    guard let ready else { return }
                    dismiss()
                    ask.submit(ready)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 300, idealWidth: 360, maxWidth: 460)
        .background(Theme.deep)
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.deep)
    }

    @ViewBuilder
    private func control(_ field: ActionForm.Field) -> some View {
        switch field.kind {
        case .time:
            FormTimeField(label: field.label, time: value(field))
        case .choice:
            FormChips(label: field.label, options: field.options, value: value(field))
        case .text:
            TextField(field.placeholder ?? field.label, text: value(field))
                .textFieldStyle(.plain)
                .font(Theme.body(14))
                .foregroundStyle(Theme.text)
                .focused($focus, equals: field.name)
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
