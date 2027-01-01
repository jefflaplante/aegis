import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// Memos in the archive view: listed newest change first, searchable, and
/// read whole. A memo written by a model says so.
struct MemoRecallView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""

    var body: some View {
        if let memo = model.memoList.open {
            MemoDetail(model: model, memo: memo)
                .swipeBack { model.closeMemo() }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 8) {
                    HUDField(label: "Search memos", placeholder: "Words to find", text: $query) { model.searchMemos(query) }
                    HUDButton(title: "Search", enabled: model.connection == .online) { model.searchMemos(query) }
                        .fixedSize()
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        let list = model.memoList
                        if let error = list.error {
                            Text(error).font(Theme.body(12)).foregroundStyle(Theme.crit)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if list.entries.isEmpty {
                            Text(list.loading != nil || !list.loaded
                                ? "Fetching memos\u{2026}"
                                : "No memos yet. A memo is written for an archived thread before it can be deleted.")
                                .font(Theme.body(12)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(list.entries) { memo in row(memo) }
                        if list.canLoadMore {
                            HUDButton(title: "Load more", tint: Theme.dim) { model.loadMoreMemos() }
                        }
                    }
                }
            }
            .onAppear { query = model.memoList.query }
        }
    }

    private func row(_ memo: ThreadMemoInfo) -> some View {
        Button { model.openMemo(memo) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(memo.title.isEmpty ? "Untitled thread" : memo.title)
                        .font(Theme.body(13)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    let state = MemoText.stateLine(memo)
                    if !state.isEmpty { HUDLabel(text: state, color: Theme.dim, size: 9) }
                }
                if memo.kind == "summary" {
                    HUDLabel(text: "Model's summary", color: Theme.warn, size: 9)
                }
                if let snippet = memo.snippet, !snippet.isEmpty {
                    Text(snippet).font(Theme.body(11)).foregroundStyle(Theme.dim).lineLimit(2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChamferedRect(cut: 6).fill(Theme.accent.opacity(0.04)))
            .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the memo")
    }
}

/// One memo, whole.
private struct MemoDetail: View {
    @ObservedObject var model: AppModel
    let memo: ThreadMemoInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(memo.title.isEmpty ? "Untitled thread" : memo.title)
                    .font(Theme.label(11)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 4)
                BarChip(title: "Back", accessibilityName: "Back to the memos") { model.closeMemo() }
            }
            let state = MemoText.stateLine(memo)
            if !state.isEmpty { Text(state).font(Theme.mono(10)).foregroundStyle(Theme.faint) }
            let kind = MemoText.kindLine(memo)
            if !kind.isEmpty {
                Text(kind)
                    .font(Theme.body(11))
                    .foregroundStyle(memo.kind == "summary" ? Theme.warn : Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.vertical, showsIndicators: false) {
                if let text = memo.summary, !text.isEmpty {
                    Text(text)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HUDLabel(
                        text: model.memoList.opening != nil ? "Fetching the memo" : "No text yet",
                        color: Theme.faint)
                }
            }
        }
    }
}
