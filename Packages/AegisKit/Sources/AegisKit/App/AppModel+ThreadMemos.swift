import AegisCore
import Foundation

/// Memos (`thread_memos`, `thread_memo_get`), behind the archived threads.
/// Shown only when the gateway offers them (AegisCore `MemoSupport`); the
/// gateway side is still settling, so this is kept small and in one place.
extension AppModel {
    static let memoPrefix = "memo_"

    /// Whether the gateway offers memos.
    public var memosAvailable: Bool {
        threadMode == .synced && MemoSupport.available(supports: gatewaySupports, settings: threadSettings)
    }

    /// Shows memos in the archive view (or archived threads again).
    public func showMemos(_ on: Bool) {
        guard memosAvailable || !on else { return }
        showingMemos = on
        memoList.close()
        if on, !memoList.loaded { searchMemos(memoList.query) }
    }

    /// Lists memos newest change first, or searches their titles and text.
    public func searchMemos(_ query: String) {
        guard memosAvailable else { return }
        let request = memoList.start(query: query, requestID: Self.memoPrefix + UUID().uuidString)
        sendMemoRequest(request)
    }

    public func loadMoreMemos() {
        guard let request = memoList.more(requestID: Self.memoPrefix + UUID().uuidString) else { return }
        sendMemoRequest(request)
    }

    /// Reads a memo whole.
    public func openMemo(_ memo: ThreadMemoInfo) {
        let request = memoList.read(memo.id, requestID: Self.memoPrefix + UUID().uuidString)
        sendMemoRequest(request)
    }

    public func closeMemo() { memoList.close() }

    private func sendMemoRequest(_ request: some Encodable & Sendable) {
        guard connection == .online, let gateway else {
            memoList.connectionLost()
            return
        }
        Task { try? await gateway.send(request) }
    }
}
