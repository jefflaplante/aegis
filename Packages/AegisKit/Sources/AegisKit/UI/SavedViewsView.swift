import AegisCore
import Accessibility
import SwiftUI

/// The Views control in the home screen's header: a menu of the saved
/// canvas views, each with its description. Choosing one opens it on the
/// canvas of the thread on screen. Shown only when the gateway lists saved
/// views; with none yet it says how to make one.
struct SavedViewsMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let items = model.savedViewMenu
        Menu {
            if items.isEmpty {
                Text(model.savedViewsEmptyText)
            } else {
                ForEach(items) { item in
                    Button(item.title) { model.openSavedView(item.id) }
                        .disabled(!model.savedViewKeysActive)
                }
            }
        } label: {
            Text("Views".uppercased())
                .font(Theme.label(11))
                .tracking(1.8)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .frame(minHeight: Theme.minTarget)
                .background(ChamferedRect(cut: 7).fill(Theme.accent.opacity(0.06)))
                .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(items.isEmpty ? "Saved views" : "Saved views (Control-Command-1 to 9)")
        .accessibilityLabel("Saved views")
        .accessibilityValue(items.isEmpty ? "none" : "\(items.count)")
    }
}

/// A short line at the bottom of the window about a view that could not be
/// opened. It takes no touches and goes away by itself.
struct SavedViewNoticeView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.body(12))
            .foregroundStyle(Theme.warn)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(ChamferedRect(cut: 7).fill(Theme.void.opacity(0.92)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.warn.opacity(0.6), lineWidth: 1))
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .allowsHitTesting(false)
            .transition(.opacity)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

#if !os(macOS)
/// The view keys for a hardware keyboard on iPad and iPhone, where there is
/// no menu bar to hold them: Control-Command-1 to 9 open the first nine
/// canvas views. Never visible; off while Config or a sheet is open, and
/// when there is no view.
struct SavedViewKeys: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            ForEach(1..<(SavedViews.keyed + 1), id: \.self) { number in
                Button("View \(number)") { model.openSavedView(number: number) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.command, .control])
            }
        }
        .disabled(!model.savedViewKeysActive)
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
#endif
