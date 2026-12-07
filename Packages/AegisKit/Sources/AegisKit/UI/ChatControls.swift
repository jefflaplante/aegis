import AegisCore
import SwiftUI

/// A small text control in the session bar: a label that lights up under
/// the pointer and fires on release.
struct BarChip: View {
    let title: String
    var detail: String?
    var tint: Color = Theme.accent
    var active = false
    var accessibilityName: String
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = pressed || hovering || active
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(Theme.label(10))
                .tracking(1.2)
                .foregroundStyle(active ? Theme.void : tint)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(Theme.label(9))
                    .foregroundStyle(active ? Theme.void.opacity(0.8) : tint.opacity(0.7))
            }
        }
        // A chip is never squeezed: the bar drops the meter first.
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: max(Theme.scaled(24), Theme.minTarget))
        .background(ChamferedRect(cut: 5).fill(active ? tint : tint.opacity(lit ? 0.2 : 0.07)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(lit ? 0.8 : 0.4), lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in
                    let fire = pressed
                    pressed = false
                    if fire { action() }
                }
        )
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// The line above the message box: which model the conversation runs on,
/// how full its context is, the command menu, and Stop while a turn runs.
struct SessionBar: View {
    let status: SessionStatus
    let busy: Bool
    /// Kiosk: show the model and the meter, no controls.
    var readOnly = false
    var modelsOpen = false
    var commandsOpen = false
    var onModels: () -> Void = {}
    var onCommands: () -> Void = {}
    var onStop: () -> Void = {}

    private var meterTint: Color {
        switch status.contextPressure {
        case 2: return Theme.crit
        case 1: return Theme.warn
        default: return Theme.accent
        }
    }

    private enum Detail { case full, numbers, none }

    var body: some View {
        // A narrow column or large text: keep the controls, shed the meter
        // (first its bar, then its numbers).
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.numbers)
            row(.none)
        }
    }

    private func row(_ detail: Detail) -> some View {
        HStack(spacing: 8) {
            if readOnly {
                HUDLabel(text: status.modelLabel, color: Theme.dim, size: 9).fixedSize()
            } else {
                BarChip(
                    title: status.modelLabel, detail: "\u{25BE}", active: modelsOpen,
                    accessibilityName: "Model: \(status.modelLabel). Change model", action: onModels)
            }
            if detail != .none { meter(bar: detail == .full) }
            Spacer(minLength: 4)
            if !readOnly {
                if busy {
                    BarChip(title: "Stop", tint: Theme.crit, accessibilityName: "Stop the current operation", action: onStop)
                }
                BarChip(title: "/", active: commandsOpen, accessibilityName: "Commands", action: onCommands)
            }
        }
    }

    /// Context use: a bar and "42k / 200k". Before the gateway has said
    /// anything there is nothing to show.
    @ViewBuilder
    private func meter(bar: Bool) -> some View {
        if let fraction = status.contextFraction {
            HStack(spacing: 7) {
                if bar {
                    SegmentedBar(fraction: fraction, tint: meterTint, cells: 14)
                        .frame(width: Theme.scaled(64), height: 6)
                }
                Text(status.contextLabel)
                    .font(Theme.mono(10))
                    .foregroundStyle(status.contextPressure > 0 ? meterTint : Theme.dim)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Context")
            .accessibilityValue("\(Int((fraction * 100).rounded())) percent, \(status.contextLabel) tokens")
        } else if !status.contextLabel.isEmpty {
            Text(status.contextLabel).font(Theme.mono(10)).foregroundStyle(Theme.dim).fixedSize()
        }
    }
}

extension ChatMenu {
    fileprivate var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MenuRowView(row: row, confirming: confirming == row.id) { onPick(row) }
            }
        }
    }
}

/// One row of a chat menu.
struct ChatMenuRow: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    var note: String?
    var selected = false
    var enabled = true
    var destructive = false
}

/// A list that opens above the message box: slash commands or models.
struct ChatMenu: View {
    let heading: String
    let rows: [ChatMenuRow]
    /// The row waiting for a second tap, if any.
    var confirming: String?
    let onPick: (ChatMenuRow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HUDLabel(text: heading, color: Theme.faint, size: 9)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)
            // As tall as its rows when there is room; otherwise it scrolls
            // in whatever height the conversation can spare.
            ViewThatFits(in: .vertical) {
                list
                ScrollView(.vertical, showsIndicators: true) { list }
            }
            .frame(maxHeight: Theme.scaled(260))
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(Theme.void.opacity(0.92)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

private struct MenuRowView: View {
    let row: ChatMenuRow
    let confirming: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        let tint = row.destructive ? Theme.warn : Theme.accent
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(row.title)
                .font(Theme.mono(12))
                .foregroundStyle(row.enabled ? (row.selected ? Theme.ok : tint) : Theme.faint)
                .lineLimit(1)
                .fixedSize()
            Text(confirming ? "Tap again to confirm" : row.detail)
                .font(Theme.body(12))
                .foregroundStyle(confirming ? Theme.warn : Theme.dim)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let note = row.note {
                HUDLabel(text: note, color: row.selected ? Theme.ok : Theme.faint, size: 8).fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .background(hovering && row.enabled ? tint.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // A tap, not a press gesture: the list has to stay scrollable.
        .onTapGesture { if row.enabled { action() } }
        .accessibilityElement()
        .accessibilityLabel("\(row.title). \(row.detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if row.enabled { action() } }
    }
}
