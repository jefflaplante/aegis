import AegisCore
import AegisScene
import SwiftUI

// The sheet a plugin draws for one of its tile's rows (`surface.sheet.v1`,
// AppModel+Sheets): a panel over the window, in the app's own frame, with
// the sheet's scene drawn as a tile's is. Its lists show every row and
// scroll with the panel; a row's actions, its menu, the questions they ask
// and Undo are the same as on a tile.
//
// The panel is the size every sheet of details is (AegisScene,
// DetailSheetSize): nearly the window's height, and no taller than what it
// shows. On a screen as narrow as a phone's it takes the width and hangs
// from the top, so its title and Close stay where they are when rows come
// and go or the keyboard rises. On a wider one a short one sits in the
// middle, and a tall one hangs from where a full one begins: a ticked row
// that changes its height does not move the rest.

struct PluginSheetView: View {
    @ObservedObject var model: AppModel

    /// How tall the sheet's content is drawn, once measured.
    @State private var contentHeight: CGFloat?
    @Environment(\.windowRoom) private var room

    var body: some View {
        // A phone's screen, upright or on its side, has no room to spare.
        let narrow = !room.roomy
        let size = room.sheet
        // Until the content is measured the panel is a short one, so it
        // grows into place.
        let hangs = !narrow && DetailSheetSize.fills(contentHeight ?? 80, of: size.height)
        let sheet = model.openSheet
        let widget = model.sheetWidget(sheet?.sheetID)
        let _ = widget == nil
            ? Perf.sheets.builtEmpty(knowsSheet: sheet?.sheetID != nil)
            : Perf.sheets.built(sheet?.requestID ?? "", now: Perf.registry.now())
        let title = widget?.title.flatMap { $0.isEmpty ? nil : $0 } ?? sheet?.title ?? ""
        ZStack(alignment: narrow ? .top : .center) {
            Theme.void.opacity(0.82)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.closeSheet() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Rectangle().fill(Theme.accent).frame(width: 3, height: 12)
                    Text(verbatim: title)
                        .font(Theme.heading(18))
                        .foregroundStyle(Theme.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    // The sheet's `detail`: quieter than its title.
                    if let detail = widget?.detail {
                        Text(verbatim: detail)
                            .font(Theme.label(11))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    if sheet?.next != nil {
                        ProgressView().controlSize(.small).tint(Theme.dim)
                    }
                    HUDButton(title: "Close", tint: Theme.dim) { model.closeSheet() }
                        .fixedSize()
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)
                Rectangle().fill(Theme.line).frame(height: 1)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let id = sheet?.sheetID, let notice = model.tileNotices[id] {
                            Text(verbatim: notice)
                                .font(Theme.body(12))
                                .foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                        if let failure = sheet?.failure {
                            Text(verbatim: failure)
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.crit)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                        } else if let widget {
                            HomeTileScene(
                                model: model, widget: widget, shared: false, demo: false, onGateway: true,
                                listsOffered: model.listActionsOffered,
                                busyActions: Set(model.pluginButtons.waiting.values
                                    .filter { $0.widgetID == widget.id }.map(\.actionID)),
                                lists: model.listOutbox, itemStates: model.home.itemStates)
                                .environment(\.sceneListInSheet, true)
                                // Not onAppear: contents still fading out
                                // are taken up again without it.
                                .onChange(of: sheet?.requestID, initial: true) { _, id in
                                    if let id { model.perfSheetShown(id) }
                                }
                        } else {
                            Text("Opening\u{2026}")
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { Measure.set(&contentHeight, to: $0, site: "plugin sheet height") }
                }
                // No taller than its content: a small collection leaves
                // no empty card under it. That limit is on the rows and not
                // on the panel, which would take the height whatever it held.
                .frame(maxHeight: contentHeight ?? 80)
                .scrollBounceBehavior(.basedOnSize)
                if let id = sheet?.sheetID { strip(id) }
            }
            .frame(maxWidth: narrow ? .infinity : size.width)
            .background(ChamferedRect(cut: 12).fill(Theme.deep))
            .overlay(ChamferedRect(cut: 12).strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
            .frame(height: hangs ? size.height : nil, alignment: .top)
            .padding(.horizontal, 12)
            .padding(.vertical, 20)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityLabel(title)
            // Escape closes it.
            .background(
                Button("Close") { model.closeSheet() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        // The answer comes in softly. Said here and not where the model
        // takes it (`handleSurfaceSheet` says why).
        .animation(.easeInOut(duration: 0.2), value: sheet?.sheetID)
        .animation(.easeInOut(duration: 0.2), value: sheet?.failure)
        .transition(.opacity)
    }

    /// The last action with its Undo, or a word about one that was not
    /// taken: under the rows, where it stays in view however long they are.
    @ViewBuilder
    private func strip(_ id: String) -> some View {
        if let sent = model.listOutbox.undoable(widgetID: id, now: Date()) {
            ListStrip(action: sent.action, text: "\(sent.action.label): \(sent.itemTitle)", button: "Undo") {
                model.undoListAction(opID: sent.opID)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        } else if let notice = model.listOutbox.notice, notice.key.widgetID == id {
            ListStrip(action: nil, text: notice.text, button: nil) {}
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
    }
}
