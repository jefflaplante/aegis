import AegisCore
import AegisDesign
import SwiftUI

/// Config > Lab results: a lab report typed in by hand and sent to the
/// vitals plugin on the owner's gateway, which keeps it with the rest of
/// their health data. Nothing typed here is kept on this device.
struct LabEntryView: View {
    /// What saving came to: how many results were saved, or why not.
    enum Saved: Equatable {
        case saved(Int)
        case problem(String)
    }

    let close: () -> Void
    let demo: Bool
    let footnote: String
    let save: (LabEntry) async -> Saved

    init(close: @escaping () -> Void, demo: Bool, footnote: String, save: @escaping (LabEntry) async -> Saved) {
        self.close = close
        self.demo = demo
        self.footnote = footnote
        self.save = save
    }

    /// Against the gateway: the vitals plugin on the owner's server, through
    /// the health upload.
    init(model: AppModel) {
        self.init(
            close: { model.showLabEntry = false }, demo: model.demoMode,
            footnote: "They go to the Health plugin on your Conduit server, in the category Labs. Your assistant cannot read that category until you switch it on there. To add from a photo or a PDF instead, give it to your assistant in the conversation: what it reads waits for you to confirm.",
            save: { await LabEntryView.gatewaySave($0) })
    }
    @State private var entry = LabEntry()
    @State private var sending = false
    @State private var problem: String?
    @State private var sent: String?
    /// Leaving with results typed in and not sent asks first.
    @State private var leaving = false

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Lab results", color: Theme.accent, size: 12)
                        Spacer()
                        HUDButton(title: "Close", tint: Theme.dim) {
                            if entry.filled.isEmpty { close() } else { leaving = true }
                        }
                    }
                    if leaving {
                        HUDPanel(title: "Not sent") {
                            note("The results typed in here have not been sent and are not kept.", color: Theme.text)
                            HStack(spacing: 8) {
                                HUDButton(title: "Keep typing") { leaving = false }
                                HUDButton(title: "Discard", tint: Theme.crit) { close() }
                            }
                        }
                    }
                    if let sent {
                        HUDPanel(title: "Saved") { note(sent, color: Theme.text) }
                    }
                    report
                    ForEach(entry.lines) { line in
                        if let index = entry.lines.firstIndex(where: { $0.id == line.id }) {
                            LabLinePanel(line: $entry.lines[index], number: index + 1) {
                                entry.lines.removeAll { $0.id == line.id }
                                if entry.lines.isEmpty { entry.lines = [LabLine()] }
                            }
                        }
                    }
                    HUDButton(title: "Another result", symbol: "plus") { entry.lines.append(LabLine()) }
                    if let problem { note(problem, color: Theme.warn) }
                    HUDButton(title: sending ? "Sending" : "Save results", prominent: true) { send() }
                        .disabled(sending)
                    note(footnote)
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .environment(\.pressesLetScroll, true)
            }
        }
        .transition(.opacity)
    }

    private var report: some View {
        HUDPanel(title: "The report") {
            DatePicker("Day the blood was drawn", selection: $entry.day, in: ...Date(), displayedComponents: .date)
                .font(Theme.body()).foregroundStyle(Theme.text).tint(Theme.accent)
            HUDField(label: "Lab", placeholder: "optional", text: $entry.lab)
        }
    }

    private func note(_ text: String, color: Color = Theme.dim) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private func send() {
        sent = nil
        problem = entry.problem()
        guard problem == nil else { return }
        guard !demo else {
            problem = "This is the demo: nothing is sent."
            return
        }
        sending = true
        let going = entry
        Task {
            defer { sending = false }
            switch await save(going) {
            case .saved(let count):
                sent = count == 1
                    ? "1 result saved. It is in Labs on your Health page, where you can delete it if it is wrong."
                    : "\(count) results saved. They are in Labs on your Health page, where you can delete one that is wrong."
                let lab = entry.lab
                entry = LabEntry(day: going.day)
                entry.lab = lab
            case .problem(let words):
                problem = words
            }
        }
    }

    static func gatewaySave(_ entry: LabEntry) async -> Saved {
        do {
            let receipt = try await GatewayHealthUploader().upload(entry.body())
            if receipt.ack.dropped > 0 {
                return .problem("Labs are switched off on the server, in the Sync and privacy tile, so nothing was saved.")
            }
            return .saved(entry.filled.count)
        } catch let error as HealthUploadError {
            return .problem(words(error))
        } catch {
            return .problem("It could not be sent. What you typed is still here.")
        }
    }

    static func words(_ error: HealthUploadError) -> String {
        let kept = " What you typed is still here."
        switch error {
        case .refused(let reason): return "The server did not take it: \(reason)." + kept
        case .notAllowed: return "This device's token may not add health data." + kept
        case .noPlugin: return "Your gateway has no vitals plugin that takes this." + kept
        case .notConfigured: return "Set up the connection to your gateway in Config first." + kept
        case .busy: return "The server is busy. Try again in a moment." + kept
        case .unreachable: return "Your gateway cannot be reached." + kept
        }
    }
}

/// One result of the report.
private struct LabLinePanel: View {
    @Binding var line: LabLine
    let number: Int
    let onRemove: () -> Void

    var body: some View {
        HUDPanel(title: line.name.isEmpty ? "Result \(number)" : line.name) {
            HUDField(label: "Test", placeholder: "Vitamin D", text: Binding(get: { line.name }, set: { line.rename($0) }))
            if line.test == nil {
                let offers = LabTest.matching(line.name).prefix(4)
                if !offers.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(offers) { test in HUDButton(title: test.label, tint: Theme.accent) { line.choose(test) } }
                    }
                } else if !line.name.isEmpty {
                    Text("Kept under this name as printed. No unit is converted and no trend is compared.")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                HUDField(label: "Value as printed", placeholder: "31", text: $line.value)
                if line.test == nil { HUDField(label: "Unit", placeholder: "ng/mL", text: $line.unit) }
            }
            if let test = line.test {
                HUDLabel(text: "Unit")
                HUDSegments(options: test.units.map { (value: $0, label: $0) }, selection: $line.unit, verbatim: true)
            }
            HUDField(label: "Reference range as printed", placeholder: "30-100", text: $line.range)
            HUDButton(title: "Remove", tint: Theme.dim, action: onRemove)
        }
    }
}
