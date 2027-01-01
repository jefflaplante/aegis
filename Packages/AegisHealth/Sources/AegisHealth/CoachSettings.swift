import AegisCore
import AegisDesign
import AegisScene
import AegisTraining
import SwiftUI

/// Settings, Coach: off with what it is, or on with the key, the model,
/// what it may read, and the way to turn it off.
struct CoachPanel: View {
    @ObservedObject var coach: Coach
    @State private var settingUp = false
    @State private var access = false
    @State private var ending = false
    @State private var newKey: String?
    @State private var tested: (ok: Bool, words: String)?
    @State private var testing = false

    var body: some View {
        HUDPanel(title: "Coach", trailing: coach.isOn ? "on" : "off") {
            if coach.isOn { on } else { off }
            if let problem = coach.problem { warn(problem) }
        }
        .sheet(isPresented: $settingUp) { CoachSetup(coach: coach) { settingUp = false } }
        .sheet(isPresented: $access) { CoachAccess(coach: coach) { access = false } }
    }

    /// Worked out from the coach's instructions and tools, Anthropic's list
    /// prices (`prices` in coach_store.go) and assumed use: 2, 5 and 14 chats
    /// a week of 2, 3 and 5 questions. Work it out again when those change.
    static let costs = """
    Anthropic bills your account for what you use. Rough cost a month, at its prices of December 2026:
    • 2 short chats a week: Sonnet $1, Opus $2
    • 5 chats a week: Sonnet $4, Opus $8
    • 2 long chats a day: Sonnet $25, Opus $50
    Long conversations and questions about long periods cost more.
    """

    @ViewBuilder private var off: some View {
        note("Optional. Ask Claude about your training, food and weight, with your own Anthropic API key. Without it nothing here changes, and nothing is sent to Anthropic.")
        note(Self.costs)
        HUDButton(title: "Set up the coach", symbol: "text.bubble") { settingUp = true }
    }

    @ViewBuilder private var on: some View {
        HUDSegments(options: Coach.Model.allCases.map { ($0, $0.title) }, selection: $coach.model, verbatim: true)
        note("The model is for new conversations. Each conversation shows what it has used and an estimate of its cost.")
        note(Self.costs)
        HUDButton(title: "What the coach may read", symbol: "eye", tint: Theme.dim) { access = true }
        HStack(spacing: 8) {
            HUDButton(title: testing ? "Testing" : "Test key", symbol: "key", tint: Theme.dim, enabled: !testing) { Task { await test() } }
            HUDButton(title: "Replace key", tint: Theme.dim) { newKey = newKey == nil ? "" : nil }
        }
        if let key = newKey {
            HUDField(label: "New key", placeholder: "sk-ant-", text: Binding(get: { key }, set: { newKey = $0 }), secure: true)
            HUDButton(title: "Keep this key", symbol: "checkmark", enabled: !key.isEmpty) {
                if coach.set(key: key) {
                    newKey = nil
                    Task { await test() }
                }
            }
        }
        if let tested {
            Text(tested.words).font(Theme.body(12)).foregroundStyle(tested.ok ? Theme.text : Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
        if ending {
            warn("This deletes the key and every conversation from this \(HostApp.device), and closes your health categories to the coach. What you logged stays.")
            HStack(spacing: 8) {
                HUDButton(title: "Turn it off", tint: Theme.warn) {
                    ending = false
                    tested = nil
                    newKey = nil
                    Task { await coach.turnOff() }
                }
                HUDButton(title: "Cancel", tint: Theme.dim) { ending = false }
            }
        } else {
            HUDButton(title: "Turn the coach off", symbol: "xmark", tint: Theme.dim) { ending = true }
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        let why = await coach.test()
        tested = (why == nil, why ?? CoachSetup.works)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func warn(_ text: String) -> some View {
        Text(text).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
    }
}

/// Under Trainer tools: a conversation for each client. Its own switch,
/// for what it sends is somebody else's.
struct ClientCoachSwitch: View {
    @ObservedObject var coach: Coach
    @AppStorage(TrainerTools.coachKey) private var on = false
    @State private var settingUp = false

    var body: some View {
        HUDSwitch(title: "Coach for clients", isOn: Binding(get: { on && coach.isOn }, set: { now in
            on = now
            settingUp = now && !coach.isOn
        }))
        note("Each client gets a conversation of their own. It reads that client's training and program, and nothing of yours or of another client; your own coach reads nothing of theirs.")
        note("What it reads goes to Anthropic, on your account: ask your client first. The coach is told \u{201C}the client\u{201D}, never the name. Off, nothing of a client goes to Anthropic.")
            .sheet(isPresented: $settingUp, onDismiss: { if !coach.isOn { on = false } }) {
                CoachSetup(coach: coach, why: "It uses the same key as your own coach, so that has to be set up first.") { settingUp = false }
            }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// Turning it on: first what is sent and to whom, then the key. Nothing
/// has gone to Anthropic before the owner agrees.
struct CoachSetup: View {
    static let photoNeedsIt = "The coach reads the label's photo. It is Claude, on your own Anthropic API key, so it has to be set up first. The photo is sent only when you send it, on the next screen."
    static let works = "Anthropic takes this key. Whether the account has credit shows with the first question."

    @ObservedObject var coach: Coach
    /// What it was opened for, when not from Settings.
    var why: String?
    let onClose: () -> Void
    @State private var agreed = false
    @State private var key = ""
    @State private var testing = false
    @State private var tested: (ok: Bool, words: String)?
    @Environment(\.openURL) private var openURL

    static let sent = [
        "What you write to the coach, and a photo of a label if you send one. The place and time it was taken are left out.",
        "What it reads to answer you: your training log and routines, your food, drink, water and supplement log, your targets, and your weight trend.",
        "If you train others and turn on Coach for clients: what you ask about a client and that client's training, without the name.",
        "Health figures and lab results only from the categories you open to it. All of them start closed.",
    ]

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Set up the coach", color: Theme.text, size: 13)
                        Spacer()
                        HUDButton(title: "Cancel", tint: Theme.dim, action: onClose)
                    }
                    if let why { text(why) }
                    if agreed { keyPanel } else { consent }
                }
                .padding(18)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var consent: some View {
        HUDPanel(title: "What is sent") {
            text("The coach is Claude, made by Anthropic. When you ask it something, this \(HostApp.device) sends to Anthropic:")
            ForEach(Self.sent, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Rectangle().fill(Theme.accent).frame(width: 5, height: 5).accessibilityHidden(true)
                    text(line)
                }
            }
            text("A question sends the whole conversation again. Nothing is sent unless you ask something.")
        }
        HUDPanel(title: "Who gets it") {
            text("It goes straight to Anthropic, under your own Anthropic account, and to nobody else. Anthropic's terms for that account say how long it is kept and what it is used for. Claude Opus 5.6 needs an account that lets Anthropic keep requests for 30 days.")
            text("Anthropic bills your account for each question.")
            HUDButton(title: "Anthropic's privacy policy", symbol: "arrow.up.right", tint: Theme.dim) {
                openURL(URL(string: "https://www.anthropic.com/legal/privacy")!)
            }
        }
        HUDPanel(title: "What it is not") {
            text("It is not a doctor, and it can be wrong. It can log food and change routines when you ask. A target, a phase or a check-in changes only when you accept it on a card.")
        }
        HUDButton(title: "I agree, go on", symbol: "arrow.right", prominent: true) { agreed = true }
    }

    @ViewBuilder private var keyPanel: some View {
        HUDPanel(title: "Your Anthropic API key") {
            text("Make one in the Claude Console and paste it here. A Claude subscription is not a key. It is kept in this \(HostApp.device)'s Keychain, and is never in a backup, an export or a log.")
            HUDButton(title: "Open the Claude Console", symbol: "arrow.up.right", tint: Theme.dim) {
                openURL(URL(string: "https://platform.claude.com/settings/keys")!)
            }
            HUDField(label: "Key", placeholder: "sk-ant-", text: $key, secure: true)
            HStack(spacing: 8) {
                HUDButton(title: testing ? "Testing" : "Test key", symbol: "key", tint: Theme.dim, enabled: !testing && !key.isEmpty) {
                    Task { await test() }
                }
                HUDButton(title: "Turn on", symbol: "checkmark", prominent: !key.isEmpty, enabled: !key.isEmpty) {
                    if coach.turnOn(key: key) {
                        key = ""
                        onClose()
                    }
                }
            }
            if let tested {
                Text(tested.words).font(Theme.body(12)).foregroundStyle(tested.ok ? Theme.text : Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = coach.problem {
                Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn)
            }
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        let why = await coach.test(key: key)
        tested = (why == nil, why ?? Self.works)
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// What the coach may read of health, category by category.
struct CoachAccess: View {
    @ObservedObject var coach: Coach
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "What the coach may read", color: Theme.text, size: 13)
                        Spacer()
                        HUDButton(title: "Done", tint: Theme.dim, action: onClose)
                    }
                    HUDPanel(title: "Health") {
                        text("Closed: the coach cannot read it. Daily: a figure a day, and for labs the latest results and their history. All: also by the hour, single readings and whole lab reports.")
                        ForEach(Coach.categories, id: \.id) { category in
                            VStack(alignment: .leading, spacing: 6) {
                                HUDLabel(text: category.title, color: Theme.text, size: 11)
                                text(category.summary)
                                HUDSegments(
                                    options: [(Coach.Level.off, "Closed"), (.summary, "Daily"), (.detail, "All")],
                                    selection: Binding(
                                        get: { coach.levels[category.id] ?? .off },
                                        set: { level in Task { await coach.setLevel(category.id, level) } }))
                            }
                        }
                    }
                    HUDPanel(title: "Food log") {
                        HUDSwitch(title: "Drinks with alcohol", isOn: Binding(
                            get: { coach.drinks }, set: { on in Task { await coach.setDrinks(on) } }))
                        text("Off, the coach reads your food log without them.")
                    }
                    text("Training, food and weight trend are always open to the coach while it is on. A figure it has read stays in that conversation until you delete the conversation.")
                    if let problem = coach.problem {
                        Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn)
                    }
                }
                .padding(18)
                .environment(\.pressesLetScroll, true)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .task { await coach.loadAccess() }
    }

    private func text(_ words: String) -> some View {
        Text(words).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}
