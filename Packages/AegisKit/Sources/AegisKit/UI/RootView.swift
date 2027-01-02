import AegisCore
import AegisDesign
import AegisFocus
import AegisScene
import AegisTraining
import SwiftUI

#if os(macOS)
import AppKit
#endif

/// The whole interface but the backdrop and the avatar, which the window
/// draws under it (see `RootView`). The home screen is the default view; the
/// canvas opens over it as a window when the agent draws. Wide windows keep
/// the presence and conversation beside the home screen; narrow ones switch
/// between home and conversation under a compact header.
struct InterfaceView: View {
    @Environment(\.dynamicTypeSize) private var systemTextSize
    @ObservedObject private var model: AppModel
    @ObservedObject private var voice: VoiceController
    /// Where the avatar goes: this view leaves the room and says where it
    /// is, and the window draws the avatar there.
    private let slot: AvatarSlot

    private enum Pane: Hashable { case home, chat, activity, training }

    /// The tabs of the narrow layout. Training is the gym logger, which
    /// reads its own store and never waits for the gateway; on the Mac it
    /// has the programme and the exercises, and runs no session.
    /// Activity is not a tab: the bolt in the corner opens it, as on a
    /// wide layout, and no tab is lit while it is open.
    private var paneOptions: [(value: Pane, label: String)] {
        var options: [(value: Pane, label: String)] = [(.home, "Home"), (.chat, "Chat")]
        if model.trainingOffered { options.append((.training, "Training")) }
        return options
    }
    @State private var pane: Pane = .home
    /// The tab the narrow layout returns to when Activity is closed.
    @State private var paneBehindActivity: Pane = .home

    /// Opens Activity over the narrow layout's tabs, or goes back to the
    /// tab it was opened from.
    private func toggleNarrowActivity() {
        if pane == .activity {
            pane = paneBehindActivity
        } else {
            paneBehindActivity = pane
            pane = .activity
        }
    }

    // MARK: Training on a wide layout

    /// Training takes the home screen's place beside the conversation. It
    /// is the same pane as the narrow layout's tab, so it stays open when
    /// the window is resized or the iPad is turned. Not on a wall display.
    private var wideTraining: Bool {
        pane == .training && model.trainingOffered && !model.kiosk
    }

    private static var trainingKey: String {
        #if os(macOS)
        " (Shift-Command-T)"
        #else
        ""
        #endif
    }

    /// The dumbbell in the corner: Training, or back to the home screen.
    /// Under a canvas, Training comes out from under it.
    private func toggleWideTraining() {
        if showsCanvas {
            model.canvasPresented = false
            pane = .training
        } else {
            toggleTraining()
        }
    }

    /// The home screen and the canvas, or Training. A canvas covers
    /// Training as it covers the home screen; Training keeps its place
    /// under it.
    private var wideStage: some View {
        ZStack {
            if !wideTraining || showsCanvas {
                Stage(model: model, showsCanvas: showsCanvas)
            }
            if wideTraining {
                TrainingDesk(model: model, bleed: 0)
                    .opacity(showsCanvas ? 0 : 1)
                    .allowsHitTesting(!showsCanvas)
                    .accessibilityHidden(showsCanvas)
            }
        }
    }

    // MARK: Phone

    /// The Training icon: Training, or back to Home.
    private func toggleTraining() {
        pane = pane == .training ? .home : .training
    }

    /// The avatar on a phone: the conversation, or back to Home.
    private func toggleChat() {
        pane = pane == .chat ? .home : .chat
    }

    /// How much of the conversation is in view on a phone, 0 to 1. It
    /// comes in from the left over the home screen.
    @State private var chatReveal: CGFloat = 0
    /// The conversation is drawn while it comes in or goes out, not only
    /// while it is the pane.
    @State private var chatMounted = false
    /// A swipe is moving it.
    @State private var chatSwiping = false
    /// What the left-edge pill says (`ChatPillCue`).
    @State private var pillCue = ChatPillCue()
    /// The pill's ripple is running.
    @State private var pillBursting = false
    @State private var pillBurstEnd: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Width of the conversation column on a wide layout, saved per device.
    @AppStorage("aegis.sidebarWidth.v1") private var storedSidebarWidth: Double = 380
    @State private var dragStartWidth: CGFloat?
    @State private var dragOffset: CGFloat = 0
    @State private var hoveringHandle = false
    #if os(macOS)
    /// How far down the home column the clock reaches (the band stops there).
    @State private var clockBottom: CGFloat?
    /// When the header strip's pause was pressed: it stays a minute after.
    @State private var pausedHereAt: Date?
    #endif

    init(model: AppModel, slot: AvatarSlot) {
        self.model = model
        self.voice = model.voice
        self.slot = slot
    }

    private var phase: CorePhase {
        model.corePhase(listening: voice.isListening, speaking: voice.isSpeaking)
    }

    /// What the avatar is showing, in words.
    private var presenceLine: String {
        return model.presenceStatus(listening: voice.isListening, speaking: voice.isSpeaking)
    }

    private func avatar() -> AvatarSlotView {
        AvatarSlotView(slot: slot, status: phase.statusText)
    }

    private var showsCanvas: Bool {
        model.canvasPresented && model.surface.canvas != nil
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("InterfaceView")
        // The size set on the iPhone or iPad, before anything is built.
        let _ = TextSize.follow(systemTextSize)
        let _ = Perf.count(.viewBodies, label: .interface)
        let _ = Perf.sheets.redrawn()
        ZStack {
            // Fonts are sized when a view is built, so a new text size
            // rebuilds the interface (the identity changes with the scale).
            GeometryReader { geometry in
                if geometry.size.width >= 900 {
                    wide(total: geometry.size.width, height: geometry.size.height)
                } else {
                    narrow
                }
            }
            .id(RootView.buildIdentity(model))
            if let sheet = model.statusSheet, !model.showSettings {
                StatusSheetView(model: model, sheet: sheet)
                    .id(RootView.buildIdentity(model))
            }
            if model.householdOpen, model.statusSheet == nil, !model.showSettings {
                HouseholdSheetView(model: model)
                    .id(RootView.buildIdentity(model))
            }
            if model.savedViewPickerOpen, model.savedViewsAvailable, model.statusSheet == nil, !model.showSettings {
                SavedViewPicker(model: model)
                    .id(RootView.buildIdentity(model))
            }
            if model.openSheet != nil, !model.showSettings {
                // What a plugin draws for a row of its tile.
                PluginSheetView(model: model)
                    .id(RootView.buildIdentity(model))
            }
            if !model.showSettings {
                HouseHost(model: model, hub: model.houseHub)
                // A camera's live view, opened from its tile or, over it,
                // from the house.
                CameraLiveHost(model: model, hub: model.cameraHub)
            }
            if model.showSettings {
                SettingsView(model: model)
                    .id(RootView.buildIdentity(model))
            }
            if model.showDiagnostics, !model.showSettings {
                DiagnosticsView(model: model)
                    .id(RootView.buildIdentity(model))
            }
            if model.showHealthSync, !model.showSettings {
                HealthSyncView(model: model, health: .shared)
                    .id(RootView.buildIdentity(model))
            }
            if model.showLabEntry, !model.showSettings {
                LabEntryView(model: model)
                    .id(RootView.buildIdentity(model))
            }
        }
        #if os(macOS)
        // Tab shows or hides the canvas. Not while Config or Training is in
        // view, where Tab moves between the fields.
        .modifier(CanvasTabKey(active: !model.showSettings && !(wideTraining && !showsCanvas)) { model.toggleCanvasFromKey() })
        #endif
        // The size of the window, for the sheets of details over it.
        .modifier(WindowRoomReader())
        // Image nodes on the canvas and in tiles fetch their bytes here.
        .environment(\.mediaFetch, MediaFetch(owner: model, load: model.mediaFetcher))
        // Links open the browser; not on a wall display.
        .environment(\.sceneLinksEnabled, !model.kiosk)
        // Device rows on tiles and the canvas send commands through the
        // model, in kiosk mode too.
        .environment(\.entityModel, model)
        .animation(.easeInOut(duration: 0.2), value: model.showSettings)
        .animation(.easeInOut(duration: 0.2), value: model.statusSheet)
        .animation(.easeInOut(duration: 0.2), value: model.householdOpen)
        .animation(.easeInOut(duration: 0.2), value: model.openSheet != nil)
        .animation(.easeInOut(duration: 0.2), value: model.savedViewPickerOpen)
        // Archived threads, "archive anyway?" and rename (thread sync).
        .modifier(ThreadSyncChrome(model: model, host: .window))
        // What the assistant asked the user to look at, floating in the
        // middle of the window over everything.
        .overlay(alignment: .center) {
            if !model.attention.isEmpty { AttentionBanner(model: model) }
        }
        // A message someone in the household relayed: a notice at the top,
        // never a line in a conversation.
        .overlay(alignment: .top) {
            RelayBanner(model: model)
                .animation(.easeInOut(duration: 0.25), value: model.relayInbox.banner?.id)
        }
        // A saved view that could not be opened: a short line that goes
        // away by itself.
        .overlay(alignment: .bottom) {
            if let notice = model.currentNotice {
                NoticeBar(notice: notice) { model.performNoticeAction(notice.id) }
            }
        }
        // A reply just arrived: the edge of the window lights up.
        .overlay {
            if let flash = model.replyFlash { ReplyFlashView(flash: flash).id(flash.id) }
        }
        // Questions asked before something happens (a list row's action,
        // archive, rename, stop, opening a link), over all of the above.
        .modifier(DecisionHost())
        // The food log sheet (AppModel+Food), from the store on this device.
        .modifier(FoodLogHost(model: model))
        // Signed in as someone without Training on the gateway.
        .onChange(of: model.trainingOffered) { _, offered in
            guard !offered else { return }
            if pane == .training { pane = .home }
            if paneBehindActivity == .training { paneBehindActivity = .home }
        }
        // The focus timer's face, from the header or the corner.
        .modifier(FocusHost(model: model))
        // An invite, or a tap on a Home Screen or Lock Screen widget.
        .onOpenURL { url in
            if model.openInvite(url) { return }
            // A programme someone sent, from Messages, Files or the Finder.
            if model.openProgramme(url) || model.openProgress(url) { return }
            #if os(iOS)
            if model.openWidget(url) { pane = .training }
            #endif
        }
        .onChange(of: model.programmesShown) { _, _ in pane = .training }
        #if os(macOS)
        .onChange(of: model.trainingToggles) { _, _ in toggleWideTraining() }
        .onChange(of: wideTraining && !showsCanvas, initial: true) { _, shown in
            if model.trainingShown != shown { model.trainingShown = shown }
            // What changed on the phone since it was last looked at.
            if shown { model.syncTraining() }
        }
        #endif
        .overlay {
            if let pending = model.pendingInvite {
                InviteView(model: model, pending: pending)
                    .id(RootView.buildIdentity(model))
            }
        }
        // A device command the gateway wants confirmed, or a code for:
        // above everything, the canvas and notifications included.
        // Under the confirmation, which a command sent from the card may raise.
        .overlay { EntityDetailHost(hub: model.entityHub, model: model) }
        .overlay {
            EntityPromptHost(
                hub: model.entityHub,
                confirm: { id, code in model.confirmEntityPrompt(id: id, code: code) },
                cancel: { id in model.cancelEntityPrompt(id: id) })
        }
        .preferredColorScheme(.dark)
        .onAppear {
            // Back from the background, a dead connection is rebuilt.
            model.observeAppLifecycle()
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--demo") {
                model.loadDemo()
                // --demo-home: home screen only. --demo-canvas: canvas open.
                // --demo-chat: the conversation on a narrow layout.
                // Plain --demo opens the canvas on the Mac and the home
                // screen on a phone.
                // --demo-text=1.5: show a text size without saving it. The
                // value is attached with "=": a bare "1.5" after the flag
                // can be taken by AppKit for a document to open, and then no
                // window is created at all.
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-text=") }),
                   let scale = Double(flag.dropFirst("--demo-text=".count)) {
                    model.previewTextScale(scale)
                }
                // --demo-page=2: the second home page in view.
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-page=") }),
                   let number = Int(flag.dropFirst("--demo-page=".count)) {
                    model.showHomePage(number: number)
                }
                // --demo-house: the house over the window.
                if arguments.contains("--demo-house") { model.houseHub.open = HouseSpec() }
                // --demo-threads=12: that many open threads, one waiting
                // on the user.
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-threads=") }),
                   let count = Int(flag.dropFirst("--demo-threads=".count)) {
                    model.loadDemoThreadCrowd(count)
                }
                // --demo-load: a full window and replies streaming, for
                // measuring (AppModel+DemoLoad).
                if arguments.contains("--demo-load") { model.loadDemoLoad() }
                if arguments.contains("--demo-wake") { voice.previewWake() }
                // --demo-member: as a household member sees it.
                if arguments.contains("--demo-member") { model.loadDemoMember() }
                if arguments.contains("--demo-notify") { model.loadDemoNotifications() }
                // --demo-household: the household space open.
                if arguments.contains("--demo-household") { model.toggleHousehold() }
                // --demo-health: Config > Health sync open (iPhone).
                if arguments.contains("--demo-health"), HealthSync.shared.available, model.healthOffered { model.showHealthSync = true }
                // --demo-labs: Config > Lab results open.
                if arguments.contains("--demo-labs"), model.healthOffered { model.showLabEntry = true }
                if arguments.contains("--demo-activity") {
                    // A narrow layout opens Activity when the switch
                    // changes; where it was already on, open it here.
                    if model.showActivity { pane = .activity } else { model.showActivity = true }
                }
                if arguments.contains("--demo-chat") { pane = .chat }
                // --demo-training: the Training pane; --demo-training=history
                // (or session, summary, programme, exercises) opens a screen.
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-training") }), model.trainingOffered {
                    pane = .training
                    model.openDemoTraining(screen: flag.split(separator: "=").dropFirst().first.map(String.init))
                }
                // --demo-food: the food log sheet on invented days (iPhone);
                // --demo-food=picked (or units, typing, line, scan, logged,
                // more) opens it in that state; --demo-food=copy (or meals,
                // search, scan, quick) where that tab used to be;
                // --demo-food=goal (or mealBuilder, supplements,
                // supplementEditor, reminders, day, drinkBuilder,
                // foodSettings) one of its screens.
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-food") }) {
                    model.openDemoFood(flag.split(separator: "=").dropFirst().first.map(String.init))
                }
                // --demo-sheet: a plugin's sheet, a mail; --demo-sheet=short:
                // one with three rows in it (DemoSheets).
                if let flag = arguments.first(where: { $0.hasPrefix("--demo-sheet") }) {
                    model.openDemoSheet(flag.split(separator: "=").dropFirst().first.map(String.init) ?? "mail")
                }
                // --demo-focus: the focus timer (FocusDemo has the states).
                if let demo = FocusDemo.current, demo.open { model.focusOpen = true }
                // --demo-widgets: the demo's figures on the Home Screen
                // and Lock Screen widgets.
                if arguments.contains("--demo-widgets") { model.writeDemoWidgets() }
                // --demo-subagent: a sub-agent's transcript open.
                if arguments.contains("--demo-subagent") { model.loadDemoSubAgent() }
                // --demo-report: a written, formatted answer on the canvas.
                if arguments.contains("--demo-report") { model.loadDemoReport() }
                if arguments.contains("--demo-canvas") || arguments.contains("--demo-report") {
                    model.canvasPresented = true
                } else if arguments.contains("--demo-home") || arguments.contains("--demo-chat")
                    || arguments.contains(where: { $0.hasPrefix("--demo-training") }) {
                    model.canvasPresented = false
                } else {
                    #if os(macOS)
                    model.canvasPresented = true
                    #else
                    model.canvasPresented = false
                    #endif
                }
            } else if model.isConfigured {
                model.connect()
            } else {
                model.showSettings = true
            }
        }
    }

    // MARK: Layouts

    /// Width limits for the conversation column. The home screen always
    /// keeps enough room for one column of tiles.
    private static let sidebarDefault: CGFloat = 380
    private static let sidebarMinimum: CGFloat = 280
    private static let contentMinimum: CGFloat = 420
    private static let activityWidth: CGFloat = 360
    private static let activityMinimum: CGFloat = 240

    /// The activity pane gives way before the home screen does: on a
    /// window too small for everything it narrows, so the home screen keeps
    /// its minimum width for as long as possible.
    private func activityWidth(total: CGFloat) -> CGFloat {
        let spare = total - 36 - Self.sidebarMinimum - 16 - Self.contentMinimum - 16
        return min(Self.activityWidth, max(Self.activityMinimum, spare))
    }

    /// The activity pane is never part of a wall display.
    private var activityShown: Bool { model.showActivity && !model.kiosk }

    private func sidebarWidth(total: CGFloat) -> CGFloat {
        let pane = activityShown ? activityWidth(total: total) + 16 : 0
        let most = max(Self.sidebarMinimum, total - Self.contentMinimum - pane)
        let wanted = (dragStartWidth.map { $0 + dragOffset }) ?? CGFloat(storedSidebarWidth)
        return min(max(wanted, Self.sidebarMinimum), most)
    }

    private func wide(total: CGFloat, height: CGFloat) -> some View {
        let sidebar = sidebarWidth(total: total)
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 10) {
                // The avatar takes the room the name, status chips and hint
                // used to: only its state line sits under it. In a short
                // window it gives its height to the conversation.
                presence(coreSize: min(260, sidebar - 40, max(110, height - 500)))
                identityRow
                HUDPanel(title: "Conversation", trailing: model.busy ? "working" : nil) {
                    ChatView(model: model, readOnly: model.kiosk).id(model.activeThreadID)
                }
            }
            .frame(width: sidebar)

            sidebarHandle(current: sidebar)

            VStack(alignment: .trailing, spacing: 6) {
                // The corner controls get a row of their own, so nothing
                // below (the canvas, the activity pane) can cover them.
                if !model.kiosk {
                    HStack(spacing: 6) {
                        #if os(macOS)
                        if let music = headerMusic {
                            NowPlayingStrip(model: model, now: music) { pausedHereAt = Date() }
                                .transition(.opacity)
                        }
                        #endif
                        if model.trainingOffered {
                            let lit = wideTraining && !showsCanvas
                            HUDIconButton(
                                symbol: "dumbbell.fill", label: (lit ? "Hide Training" : "Show Training") + Self.trainingKey,
                                tint: lit ? Theme.accent : Theme.dim, lit: lit, action: toggleWideTraining)
                        }
                        cornerControls(activityShown: model.showActivity) { model.showActivity.toggle() }
                    }
                    #if os(macOS)
                    .animation(.easeInOut(duration: 0.3), value: headerMusic != nil)
                    #endif
                }
                HStack(alignment: .top, spacing: 0) {
                    // The canvas covers the home screen, not the conversation, so
                    // the user can keep talking about what is on it. Both follow the
                    // divider: the canvas re-lays itself out for the width it gets.
                    wideStage

                    if activityShown {
                        // A column of its own: the home screen and canvas give up
                        // the room and re-lay themselves out.
                        HUDPanel(title: "Activity", trailing: "\(model.trace.count)", tint: Theme.info) {
                            ActivityView(model: model)
                        }
                        .frame(width: activityWidth(total: total))
                        .padding(.leading, 16)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            #if os(macOS)
            .onPreferenceChange(HomeClockBottomKey.self) { clockBottom = $0 }
            // Ridgeline behind the home column's top, while spot plays: from
            // the window's top edge (past the padding) to the clock's bottom,
            // and out to the window's right edge. It stops at the divider,
            // clear of the avatar.
            .background(alignment: .topLeading) {
                if headerMusic?.playing == true, let clockBottom {
                    GeometryReader { column in
                        let below = clockBottom - column.frame(in: .global).minY
                        if below > 0 {
                            HeaderRidgelineBand()
                                .frame(width: column.size.width + 18, height: below + 18)
                                .offset(y: -18)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 1.2), value: headerMusic?.playing == true)
            #endif
        }
        .padding(18)
        .animation(.easeInOut(duration: 0.2), value: activityShown)
    }

    /// The border between the conversation and the home screen. Drag it to
    /// resize; double-click (or double-tap) to return to the default width.
    private func sidebarHandle(current: CGFloat) -> some View {
        let active = dragStartWidth != nil || hoveringHandle
        return Rectangle()
            .fill(Color.clear)
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .overlay(
                Rectangle()
                    .fill(active ? Theme.accent.opacity(0.8) : Theme.line.opacity(0.6))
                    .frame(width: active ? 2 : 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartWidth == nil { dragStartWidth = current }
                        dragOffset = value.translation.width
                    }
                    .onEnded { value in
                        let start = dragStartWidth ?? current
                        // Keep the clamped result, not the raw drag.
                        dragOffset = value.translation.width
                        storedSidebarWidth = Double(min(max(start + value.translation.width, Self.sidebarMinimum), 2000))
                        dragStartWidth = nil
                        dragOffset = 0
                    }
            )
            .onTapGesture(count: 2) { storedSidebarWidth = Double(Self.sidebarDefault) }
            #if os(macOS)
            .onHover { inside in
                hoveringHandle = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            #endif
            .accessibilityLabel("Conversation width")
            .accessibilityValue("\(Int(current)) points")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 40 : -40
                storedSidebarWidth = Double(min(max(current + step, Self.sidebarMinimum), 2000))
            }
    }

    private var narrow: some View {
        ZStack {
            if PhoneLayout.applies { phone } else { narrowTabs }

            if showsCanvas {
                CanvasOverlay(model: model, inset: 10)
                    .equatable()
                    .transition(.opacity)
            }
        }
    }

    /// The narrow layout of an iPad split or a narrow Mac window: the
    /// header with the status pills, and tabs.
    private var narrowTabs: some View {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    avatar().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 6) {
                        HUDLabel(text: model.assistantName, color: Theme.text, size: 13)
                        HUDLabel(text: presenceLine, color: phase.tint, size: 10)
                        statusPills
                    }
                    Spacer()
                    if !model.kiosk {
                        // Activity takes the place of the tab below.
                        cornerControls(activityShown: pane == .activity) { toggleNarrowActivity() }
                    }
                }
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 1.5) { leaveKioskForConfig() }
                if let notice = wakeNotice { notice }
                if model.kiosk {
                    // A wall display shows the home screen; requests are spoken.
                    HomeView(model: model).equatable()
                        .modifier(CoveredByCanvas(covered: showsCanvas))
                        .modifier(CoveredByHouse(hub: model.houseHub))
                } else {
                    HUDSegments(options: paneOptions, selection: $pane)
                    switch pane {
                    case .home:
                        HomeView(model: model).equatable()
                            .modifier(CoveredByCanvas(covered: showsCanvas))
                            .modifier(CoveredByHouse(hub: model.houseHub))
                    case .chat:
                        ChatView(model: model).id(model.activeThreadID)
                    case .activity:
                        ActivityView(model: model)
                    case .training:
                        TrainingDesk(model: model)
                    }
                }
            }
            .padding(14)
            // The chips over the conversation ask for the activity pane by
            // flipping the wide layout's switch: here that opens or closes
            // Activity too.
            .onChange(of: model.showActivity) { _, _ in if !model.kiosk { toggleNarrowActivity() } }
    }

    // MARK: Phone layout

    /// A phone: one header row, the panes under it, and the conversation
    /// at the left edge (see `ChatEdgePill`).
    private var phone: some View {
        VStack(spacing: 10) {
            phoneHeader
            if let notice = wakeNotice { notice }
            if model.kiosk {
                // A wall display shows the home screen; requests are spoken.
                HomeView(model: model).equatable()
                    .modifier(CoveredByCanvas(covered: showsCanvas))
                    .modifier(CoveredByHouse(hub: model.houseHub))
            } else {
                phonePanes
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .onChange(of: model.showActivity) { _, _ in if !model.kiosk { toggleNarrowActivity() } }
        .onChange(of: pane) { old, new in paneChanged(from: old, to: new) }
        .onChange(of: phase) { old, new in
            pillCue.phaseChanged(
                from: old.pillActivity, oldKey: old.pillKey, to: new.pillActivity, newKey: new.pillKey,
                inChat: pane == .chat, now: Date().timeIntervalSinceReferenceDate)
        }
        .onChange(of: pillCue.burstCount) { _, _ in startPillBurst() }
        .onAppear {
            if pane == .chat { chatReveal = 1 }
            if model.demoMode { demoPill() }
        }
    }

    /// Four icons share the corner: a little narrower than a finger's 44
    /// points, and as tall.
    static let phoneIconWidth: CGFloat = 40

    /// The header on a phone, one row: the avatar (a tap opens the
    /// conversation), the name and the date, the state in a line that
    /// opens the gateway details, and the corner icons.
    private var phoneHeader: some View {
        PhoneHeaderRow(
            name: model.assistantName, badges: phoneBadges, presence: presenceLine, presenceColor: phase.tint,
            open: model.kiosk ? nil : { model.statusSheet = $0 }
        ) {
            phoneAvatar
        } icons: {
            if !model.kiosk {
                let width = Self.phoneIconWidth
                HStack(spacing: 0) {
                    FocusHeaderIcon(focus: .shared, open: model.focusOpen, width: width) { model.focusOpen.toggle() }
                    if model.trainingOffered {
                        PhoneHeaderIcon(symbol: "dumbbell.fill", label: "Training", lit: pane == .training, width: width) {
                            toggleTraining()
                        }
                    }
                    PhoneHeaderIcon(
                        symbol: "bolt.fill", label: "Activity", lit: pane == .activity, width: width
                    ) { toggleNarrowActivity() }
                    PhoneHeaderIcon(symbol: "gearshape.fill", label: "Config", width: width) { model.showSettings = true }
                }
                // The icons' touch areas reach into the margin.
                .padding(.trailing, -8)
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 1.5) { leaveKioskForConfig() }
    }

    /// The avatar, lit while the conversation is open. A dot at its corner
    /// while the household has something unread.
    private var phoneAvatar: some View {
        let lit = pane == .chat
        let unread = model.householdAvailable && model.relayAvailable && model.relayInbox.unreadCount > 0
        return avatar()
            .frame(width: 48, height: 48)
            .overlay {
                Circle()
                    .strokeBorder(Theme.accent.opacity(0.85), lineWidth: 1.5)
                    .shadow(color: Theme.accent.opacity(0.8), radius: 8)
                    .background(Circle().fill(Theme.accent.opacity(0.06)).blur(radius: 6))
                    .padding(-4)
                    .opacity(lit ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: lit)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if unread {
                    Circle()
                        .fill(Theme.info)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Theme.void, lineWidth: 2).padding(-2))
                        .offset(x: 1, y: -1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Circle())
            .onTapGesture { if !model.kiosk { toggleChat() } }
            .accessibilityAddTraits(model.kiosk ? [] : .isButton)
            .accessibilityHint(model.kiosk ? "" : (lit ? "Back to Home" : "Opens the conversation"))
            .accessibilityAction { if !model.kiosk { toggleChat() } }
    }

    /// The status badges of the other layouts: who is signed in, Online
    /// and Tailnet, each of these two opening its own details.
    private var phoneBadges: [PhoneBadge] {
        var badges: [PhoneBadge] = []
        if let who = model.memberAccess.signedInAs {
            badges.append(PhoneBadge(id: "member", label: who, color: Theme.info))
        }
        badges.append(.gateway(model.connection))
        if model.connection == .online, case .lan(let encrypted) = model.activeRoute?.kind {
            badges.append(PhoneBadge(
                id: "lan", label: encrypted ? "LAN" : "LAN unencrypted", short: encrypted ? nil : "LAN plain",
                color: encrypted ? Theme.accent : Theme.warn, opens: .gateway))
        } else if case .running = model.tailnet {
            badges.append(PhoneBadge(id: "tailnet", label: "Tailnet", color: Theme.accent, opens: .tailnet))
        } else if case .needsLogin = model.tailnet {
            badges.append(PhoneBadge(
                id: "tailnet", label: "Tailnet needs approval", short: "Approve tailnet", color: Theme.warn,
                pulsing: true, opens: .tailnet))
        }
        return badges
    }

    /// The home screen covered by the conversation, at rest.
    private var chatCovers: Bool { pane == .chat && !chatSwiping && chatReveal >= 1 }

    /// The panes on a phone. Home stays under the conversation, which
    /// comes in over it from the left; Training and Activity take its place.
    private var phonePanes: some View {
        GeometryReader { geo in
            // The conversation slides from the screen's edge, past the
            // margin.
            let span = geo.size.width + 14
            ZStack(alignment: .topLeading) {
                switch pane {
                case .home, .chat:
                    HomeView(model: model).equatable()
                        .modifier(CoveredByCanvas(covered: showsCanvas || chatCovers))
                        .modifier(CoveredByHouse(hub: model.houseHub))
                        .opacity(chatCovers ? 0 : 1)
                        .accessibilityHidden(pane == .chat)
                case .activity:
                    ActivityView(model: model)
                case .training:
                    TrainingDesk(model: model)
                }
                if chatMounted || pane == .chat {
                    ChatView(model: model).id(model.activeThreadID)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .background {
                            // Solid while it moves over the home screen; at
                            // rest the window's backdrop shows, as before.
                            Theme.void
                                .padding(.leading, -14)
                                .padding(.bottom, -40)
                                .opacity(chatCovers ? 0 : 1)
                                .overlay(alignment: .trailing) {
                                    Rectangle().fill(Theme.accent.opacity(0.5)).frame(width: 1)
                                        .opacity(chatCovers ? 0 : 1)
                                }
                        }
                        .offset(x: -(1 - chatReveal) * span)
                        .accessibilityHidden(pane != .chat)
                }
                if pane == .home, !showsCanvas, chatReveal == 0 {
                    ChatEdgePill(phase: phase, cue: pillCue, bursting: pillBursting) { pane = .chat }
                        // At the screen's edge, in the middle of the panes.
                        .position(
                            x: -14 + (ChatEdgePill.inset + ChatEdgePill.width) / 2,
                            y: geo.size.height / 2)
                        .transition(.opacity)
                }
                #if canImport(UIKit)
                chatEdgeZones(span: span, height: geo.size.height, width: geo.size.width)
                #endif
            }
        }
    }

    #if canImport(UIKit)
    /// Where the swipes start: on Home the strip at the left edge brings
    /// the conversation in; with it open, a swipe to the left from either
    /// edge puts it away (the middle is the threads' own swipe).
    @ViewBuilder
    private func chatEdgeZones(span: CGFloat, height: CGFloat, width: CGFloat) -> some View {
        let zone = CGFloat(ChatEdgeSwipe.zoneWidth)
        let enabled = !showsCanvas && model.statusSheet == nil && !model.householdOpen && !model.showSettings
            && !model.savedViewPickerOpen && model.openSheet == nil
        let opening = pane != .chat
        let edgeArea = ChatEdgeTouchArea(
            enabled: enabled && (pane == .home || pane == .chat), opening: opening,
            began: {
                chatSwiping = true
                chatMounted = true
            },
            moved: { travel in
                chatReveal = CGFloat(ChatEdgeSwipe.reveal(travel: travel, width: Double(span), opening: opening))
            },
            ended: { travel, velocity in
                let commits = ChatEdgeSwipe.commits(
                    travel: travel, velocity: velocity, width: Double(span), opening: opening)
                chatSwiping = false
                #if os(iOS)
                if commits { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
                #endif
                if commits {
                    pane = opening ? .chat : .home
                } else {
                    settleChat(at: opening ? 0 : 1)
                }
            },
            cancelled: {
                chatSwiping = false
                settleChat(at: pane == .chat ? 1 : 0)
            })
        edgeArea
            .frame(width: zone, height: height)
            .position(x: -14 + zone / 2, y: height / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        if pane == .chat {
            edgeArea
                .frame(width: zone, height: height)
                .position(x: width + 14 - zone / 2, y: height / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
    #endif

    private var chatSlide: Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    /// The conversation slides to fully in (1) or out (0), and is let go
    /// once it is out.
    private func settleChat(at target: CGFloat) {
        withAnimation(chatSlide) {
            chatReveal = target
        } completion: {
            if pane != .chat, !chatSwiping, chatReveal == 0 { chatMounted = false }
        }
    }

    /// The pane changed, by a tap, a swipe, a widget or the demo: the
    /// conversation comes in, goes out to Home, or makes way at once for
    /// Training or Activity.
    private func paneChanged(from old: Pane, to new: Pane) {
        guard PhoneLayout.applies else { return }
        if new == .chat {
            pillCue.chatOpened()
            chatMounted = true
            if !chatSwiping { settleChat(at: 1) }
        } else if old == .chat, new == .home {
            settleChat(at: 0)
        } else {
            var now = Transaction()
            now.disablesAnimations = true
            withTransaction(now) {
                chatReveal = 0
                chatMounted = false
            }
        }
    }

    /// A ripple from the pill: with motion, its rings until the last has
    /// run out; with Reduce Motion, the pill's still glow for the burst.
    private func startPillBurst() {
        pillBursting = true
        pillBurstEnd?.cancel()
        let count = pillCue.burstCount
        let seconds = reduceMotion ? ChatPillCue.burstSeconds : ChatPillCue.tailSeconds
        pillBurstEnd = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, pillCue.burstCount == count else { return }
            pillBursting = false
        }
    }

    /// `--demo-pill=thinking` (or `waiting`): the assistant starts to think
    /// a few seconds after launch, on Home; `waiting` then finishes, so the pill
    /// shows a reply waiting. Bare `--demo` leaves the demo's busy thread.
    private func demoPill() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.first(where: { $0.hasPrefix("--demo-pill=") }) else { return }
        let mode = String(flag.dropFirst("--demo-pill=".count))
        model.setDemoPresence(thinking: false)
        guard mode != "idle" else { return }
        // Late enough to put away the demo's relay notice first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            model.setDemoPresence(thinking: true)
            guard mode == "waiting" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.setDemoPresence(thinking: false) }
        }
    }

    // MARK: Zones

    private func presence(coreSize: CGFloat) -> some View {
        VStack(spacing: 10) {
            avatar()
                .frame(width: coreSize, height: coreSize)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 1.5) { leaveKioskForConfig() }
            // What the avatar is showing, in words and in its color.
            // Not animated: it changes with every tool a reply starts and
            // ends, and an animation has the system lay out and compare the
            // whole interface for each of its frames. A fade of these few
            // words was more than half of what a streaming reply cost.
            HUDLabel(text: presenceLine, color: phase.tint, size: 10)
            if let notice = wakeNotice { notice }
        }
        .frame(maxWidth: .infinity)
    }

    /// Who this is and whether it is reachable, on one line above the
    /// conversation.
    private var identityRow: some View {
        HStack(alignment: .center, spacing: 8) {
            HUDLabel(text: model.assistantName, color: Theme.text, size: 13)
                .layoutPriority(1)
            Spacer(minLength: 6)
            HStack(spacing: 6) { statusPillItems }
        }
        .padding(.horizontal, 2)
    }

    #if os(macOS)
    /// What spot is playing, for the strip and the band: nil when nothing
    /// plays (a pause pressed on the strip keeps it a minute).
    private var headerMusic: NowPlaying? {
        HeaderMusic.shown(NowPlaying.find(in: HomeBoard.merged(home: model.home.widgets, session: model.surface.widgets)), pausedHereAt: pausedHereAt)
    }
    #endif

    /// The focus timer, Activity (a bolt) and Config (a gear): the window's
    /// upper right corner. Not on a wall display.
    private func cornerControls(activityShown: Bool, toggleActivity: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            FocusCornerButton(focus: .shared, open: model.focusOpen) { model.focusOpen.toggle() }
            HUDIconButton(
                symbol: "bolt.fill",
                label: activityShown ? "Hide Activity (Shift-Command-A)" : "Show Activity (Shift-Command-A)",
                tint: activityShown ? Theme.info : Theme.dim, lit: activityShown, action: toggleActivity)
            HUDIconButton(symbol: "gearshape.fill", label: "Config (Command-comma)") { model.showSettings = true }
        }
    }

    /// In kiosk mode there is no Config button. Holding the avatar for a
    /// moment leaves kiosk mode and opens Config (touch or mouse).
    private func leaveKioskForConfig() {
        guard model.kiosk else { return }
        model.setKiosk(false)
        model.showSettings = true
    }

    /// Why wake listening is not working, when it is not. What to say to
    /// be heard is the message box's hint (ChatView); a wall display has no
    /// message box, so it is shown here there.
    private var wakeNotice: Text? {
        guard voice.wakeArmed else { return nil }
        if let problem = voice.wakeProblem {
            return Text(problem).font(Theme.body(11)).foregroundColor(Theme.warn)
        }
        guard model.kiosk, let phrase = model.wakePhrase else { return nil }
        return Text("Say \u{201C}\(phrase)\u{201D}").font(Theme.body(12)).foregroundColor(Theme.dim)
    }

    private var statusPills: some View {
        // Side by side when there is room, stacked when there is not; a
        // truncated status is worse than a taller header.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { statusPillItems }
            VStack(alignment: .leading, spacing: 4) { statusPillItems }
        }
    }

    @ViewBuilder
    private var statusPillItems: some View {
        Group {
            // Who this is, on a household member's connection: their
            // name, in the colour of information, not of a warning.
            if let who = model.memberAccess.signedInAs {
                StatusPill(label: who, color: Theme.info)
            }
            switch model.connection {
            case .online:
                badge(StatusPill(label: "Online", color: Theme.ok), opens: .gateway)
            case .connecting:
                badge(StatusPill(label: "Connecting", color: Theme.info, pulsing: true), opens: .gateway)
            case .retrying(let reason):
                badge(StatusPill(label: reason, color: Theme.warn, pulsing: true), opens: .gateway)
            case .failed(let reason):
                badge(StatusPill(label: reason, color: Theme.crit), opens: .gateway)
            case .idle:
                badge(StatusPill(label: "Standby", color: Theme.dim), opens: .gateway)
            }
            if model.connection == .online, case .lan(let encrypted) = model.activeRoute?.kind {
                badge(
                    StatusPill(label: encrypted ? "LAN" : "LAN unencrypted", color: encrypted ? Theme.accent : Theme.warn),
                    opens: .gateway)
            } else if case .running = model.tailnet {
                badge(StatusPill(label: "Tailnet", color: Theme.accent), opens: .tailnet)
            } else if case .needsLogin = model.tailnet {
                badge(StatusPill(label: "Tailnet needs approval", color: Theme.warn, pulsing: true), opens: .tailnet)
            }
        }
    }

    /// A status badge opens its details. Not on a wall display, which has
    /// no controls.
    @ViewBuilder
    private func badge(_ pill: StatusPill, opens sheet: StatusSheet) -> some View {
        if model.kiosk {
            pill
        } else {
            let hint = sheet == .gateway ? "Show gateway details" : "Show tailnet details"
            Button { model.statusSheet = sheet } label: { pill.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(hint)
                .accessibilityHint(hint)
        }
    }
}

#if os(macOS)
/// Installs the menu bar item once a window exists, handing it the action
/// that opens another main window after this one is closed. The window
/// group must have the id "main" (AegisMacApp).
struct MenuBarInstaller: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .onAppear {
                let open = openWindow
                guard !ProcessInfo.processInfo.arguments.contains("--demo") else {
                    // The demo has no menu bar item, but --demo-focus is
                    // there to show the timer's.
                    if FocusDemo.current != nil { FocusMenuBar.shared.install { open(id: "main") } }
                    return
                }
                MenuBarController.shared.install(model: model) { open(id: "main") }
                FocusMenuBar.shared.install { MenuBarController.shared.showMainWindow() }
            }
    }
}

/// Plain Tab toggles the canvas. The key is looked at before the message
/// box sees it; when there is no canvas to show it is passed on untouched.
private struct CanvasTabKey: ViewModifier {
    let active: Bool
    let toggle: () -> Bool

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onDisappear { remove() }
            .onChange(of: active) { active ? install() : remove() }
    }

    private func install() {
        guard active, monitor == nil else { return }
        let toggle = self.toggle
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 48 is the Tab key. With any modifier it keeps its usual
            // meaning (Shift-Tab, Control-Tab, Command-Tab).
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard event.keyCode == 48, modifiers.isEmpty else { return event }
            let handled = MainActor.assumeIsolated { toggle() }
            return handled ? nil : event
        }
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
#endif

/// The home screen with the canvas over it, drawn as a view tree of its own
/// (the wide layout).
///
/// Why. A reply streaming in changes the conversation many times a second,
/// and each change makes the system go over the tree the conversation is
/// in: what depends on what moved is found by walking, and the walk grows
/// with everything in the tree, whether or not it moved. With a home screen
/// of many tiles and a canvas of tables in the same tree, every flush of
/// streamed text cost a tenth of a second and more. Here the conversation's
/// changes walk the conversation, and this tree is looked at when the home
/// screen or the canvas changes.
///
/// This view watches the model and does nothing but compare: the tree is
/// handed a new root only when what it shows differs (`StageTree`). Handing
/// one over is not cheap (the tree takes its surroundings anew and goes
/// over everything in it), so it must not happen for a tool call.
private struct Stage: View {
    @ObservedObject var model: AppModel
    let showsCanvas: Bool

    var body: some View {
        StageTree(
            model: model, home: HomeInputs(model), canvas: showsCanvas ? CanvasInputs(model) : nil)
            .equatable()
    }
}

private struct StageTree: View, Equatable {
    let model: AppModel
    /// What the two show, as when this was made: compared, not read.
    let home: HomeInputs
    /// Nil with the canvas closed.
    let canvas: CanvasInputs?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowInView) private var windowInView
    @Environment(\.windowFocused) private var windowFocused
    @Environment(\.decisionCenter) private var decisionCenter
    @Environment(\.mediaFetch) private var mediaFetch
    @Environment(\.sceneLinksEnabled) private var sceneLinksEnabled

    nonisolated static func == (lhs: StageTree, rhs: StageTree) -> Bool {
        lhs.model === rhs.model && lhs.home == rhs.home && lhs.canvas == rhs.canvas
    }

    var body: some View {
        // Laid out inside the interface, which keeps clear of the screen's
        // edges and the keyboard: the tree must not do so again.
        OwnTree(keepsClear: false) {
            ZStack {
                HomeView(model: model).equatable()
                    .modifier(CoveredByCanvas(covered: canvas != nil))
                    .modifier(CoveredByHouse(hub: model.houseHub))
                if canvas != nil {
                    CanvasOverlay(model: model)
                        .equatable()
                        .transition(.opacity)
                }
            }
            // The model animates a move on either surface; an animation
            // does not reach into a tree of its own.
            .animation(.easeInOut(duration: 0.25), value: home.home.arrangement)
            .animation(.easeInOut(duration: 0.25), value: canvas?.surface.arrangement)
            // A tree of its own is not told the surrounding environment:
            // what the home screen and the canvas read of it is handed on.
            // Something new they read must be added here.
            .environment(\.scenePhase, scenePhase)
            .environment(\.windowInView, windowInView)
            .environment(\.windowFocused, windowFocused)
            .environment(\.decisionCenter, decisionCenter)
            .environment(\.mediaFetch, mediaFetch)
            .environment(\.sceneLinksEnabled, sceneLinksEnabled)
            .environment(\.entityModel, model)
            .preferredColorScheme(.dark)
        }
    }
}
