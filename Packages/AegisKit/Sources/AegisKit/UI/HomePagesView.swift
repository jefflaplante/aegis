import AegisCore
import Accessibility
import AegisScene
import SwiftUI

/// The row of home pages above the tiles: each page's number and name, the
/// one in view marked. Click or tap one to go to it. Shown only when there
/// is more than one page.
struct HomePageStrip: View {
    let pages: [HomePageTiles]
    /// The id of the page in view.
    let current: String
    let select: (String) -> Void
    /// Pages with a tile placed by hand: their context menu offers "Reset
    /// page layout" (`surface.layout.v1`).
    var resettable: Set<String> = []
    var reset: ((String) -> Void)? = nil

    var body: some View {
        rows
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Home pages")
            .accessibilityValue(pages.first { $0.id == current }.map { "\($0.spokenName), of \(pages.count)" } ?? "")
    }

    /// Names on every entry when they fit. On the Mac, as the window
    /// narrows, the entries give up their names one at a time from the
    /// right, the left-most keeping theirs longest (the page in view keeps
    /// its name); on iPad, all at once, with the name of the page in view.
    /// Past numbers alone the row scrolls.
    @ViewBuilder
    private var rows: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            // Not beside a spacer: a stack would give the row only half.
            CollapsingChipRow(spacing: Self.spacing) {
                ForEach(pages) { page in
                    ViewThatFits(in: .horizontal) {
                        entry(page, showsName: true).fixedSize(horizontal: true, vertical: false)
                        entry(page, showsName: page.id == current).fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) { row(names: false) }
        }
        #else
        ViewThatFits(in: .horizontal) {
            row(names: true)
            row(names: false)
            ScrollView(.horizontal, showsIndicators: false) { row(names: false) }
        }
        #endif
    }

    private static let spacing: CGFloat = 6

    private func row(names: Bool) -> some View {
        HStack(spacing: Self.spacing) {
            ForEach(pages) { page in
                entry(page, showsName: names || page.id == current)
            }
            Spacer(minLength: 0)
        }
    }

    private func entry(_ page: HomePageTiles, showsName: Bool) -> some View {
        let selected = page.id == current
        return Button {
            select(page.id)
        } label: {
            HomePageChip(page: page, selected: selected, showsName: showsName)
        }
        .buttonStyle(.plain)
        .help(page.number <= HomePages.keyed
            ? "\(page.page.name) (Option-Command-\(page.number))" : page.page.name)
        .accessibilityLabel(page.spokenName)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        // Always applied, so the entry keeps its structure as pages come
        // and go from the set; empty, it shows no menu.
        .contextMenu {
            if let reset, resettable.contains(page.id) {
                Button("Reset page layout") { reset(page.id) }
            }
        }
    }

    /// Says which page is now in view, for VoiceOver.
    @MainActor
    static func announce(_ page: HomePageTiles) {
        AccessibilityNotification.Announcement(page.spokenName).post()
    }
}

/// One page as the strip draws it: its number in a box and its name.
struct HomePageChip: View {
    let page: HomePageTiles
    let selected: Bool
    var showsName = true

    var body: some View {
        HStack(spacing: 6) {
            Text("\(page.number)")
                .font(Theme.mono(11))
                .monospacedDigit()
                .foregroundStyle(selected ? Theme.void : Theme.dim)
                .frame(minWidth: Theme.scaled(18))
                .padding(.vertical, 2)
                .background(ChamferedRect(cut: 4).fill(selected ? Theme.accent : Theme.accent.opacity(0.06)))
            if showsName {
                HUDLabel(text: page.page.name, color: selected ? Theme.accent : Theme.dim, size: 10)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: Theme.pillTarget)
        .background(ChamferedRect(cut: 6).fill(Theme.accent.opacity(selected ? 0.12 : 0.03)))
        .overlay(ChamferedRect(cut: 6).strokeBorder(selected ? Theme.accent.opacity(0.8) : Theme.line, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

#if !os(macOS)
/// The page keys for a hardware keyboard on iPad and iPhone, where there is
/// no menu to hold them: Option-Command-1 to 9 and Option-Command-Left and
/// Right. Plain Command-digit is left alone. Never visible; off while
/// Config or a sheet is open, or with one page.
struct HomePageKeys: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            ForEach(1..<(HomePages.keyed + 1), id: \.self) { number in
                Button("Page \(number)") { model.showHomePage(number: number) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.command, .option])
            }
            Button("Previous Page") { model.stepHomePage(by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next Page") { model.stepHomePage(by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .disabled(!model.homePageKeysActive)
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
#endif
