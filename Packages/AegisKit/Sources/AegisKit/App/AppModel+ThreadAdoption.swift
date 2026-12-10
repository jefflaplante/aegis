import AegisCore
import Foundation

/// Offering this device's own threads to the gateway (`adopt`), and what
/// the answers do to them (AppModel+ThreadSync for the rest).
extension AppModel {
    // MARK: Adoption

    /// Offers the threads this device kept on its own to the gateway, the
    /// first time the gateway keeps threads for this identity (and again
    /// after a fall back).
    func startAdoption() {
        threadRound.adoption.begin()
        let plan = ThreadAdopt.plan(local: threads.map(threadSummary), board: threadBoard.threads)
        for batch in plan.adopt { offer(batch) }
        for thread in plan.create { queueCreate(thread.id, title: thread.title) }
        finishAdoptionIfDone()
    }

    /// Queues one `adopt` of these entries.
    func offer(_ entries: [ThreadSpecOut]) {
        guard !entries.isEmpty else { return }
        let requestID = newThreadRequestID()
        threadRound.adoption.offered(requestID: requestID, entries: entries)
        for entry in entries {
            threadRound.attempted.insert(entry.id)
            if threads.first(where: { $0.id == entry.id })?.stopOnDisconnect == true { threadRound.policies.insert(entry.id) }
        }
        threadUpdates.enqueue(ThreadEdit(requestID: requestID, kind: .adopt(entries)))
    }

    func queueCreate(_ id: String, title: String) {
        threadRound.attempted.insert(id)
        guard threadBoard.thread(id) == nil, !threadUpdates.creating.contains(id) else { return }
        threadUpdates.enqueue(ThreadEdit(requestID: newThreadRequestID(), kind: .create(id: id, title: title)))
    }

    func adoptAnswered(_ ack: ThreadAckIn) {
        var retry = false
        for adopted in ack.adopted {
            let target = adopted.mappedTo ?? adopted.id
            let mapped = ack.threads.first(where: { $0.id == target }) ?? threadBoard.thread(target)
            if let offer = threadRound.adoption.offers[adopted.localID],
               AdoptionRound.releasesOffer(offeredKey: offer.sessionKey, mapped: mapped) {
                // Taken into a thread on another session (this device's Main
                // into the shared Main's home): the gateway holds it.
                threadRound.released.insert(offer.sessionKey)
            }
            if threadRound.policies.contains(adopted.localID), let mapped, !mapped.main, !mapped.stopOnDisconnect {
                threadUpdates.enqueue(ThreadEdit(
                    requestID: newThreadRequestID(),
                    kind: .policy(id: mapped.id, on: true, graceSeconds: Threads.disconnectGraceSeconds)))
            }
        }
        for refused in ack.refused {
            if let registered = refused.registeredAs, let thread = threadBoard.thread(registered),
               let offer = threadRound.adoption.offers[refused.localID] {
                // Already a thread of the list: nothing of it is lost.
                if AdoptionRound.releasesOffer(offeredKey: offer.sessionKey, mapped: thread) {
                    threadRound.released.insert(offer.sessionKey)
                }
                continue
            }
            if adoptRefused(refused) { retry = true }
        }
        threadRound.adoption.answered(ack.requestID, retryNeeded: retry)
        finishAdoptionIfDone()
    }

    /// Applies a refusal to the conversation that was offered (never to the
    /// gateway's own Main). Returns whether it is to be offered again.
    func adoptRefused(_ refused: ThreadAckIn.Refused) -> Bool {
        let refs = threads.map(localRef)
        guard let id = threadRound.adoption.conversation(for: refused.localID, in: refs),
              let index = threads.firstIndex(where: { $0.id == id }) else { return false }
        let mainEntry = refused.localID == Threads.mainID || threads[index].origin == Threads.mainID
        switch ThreadAdopt.refusal(code: refused.code, message: refused.message, mainEntry: mainEntry) {
        case .archived:
            // In the archive: the local copy goes when the list is lined up
            // (what was being written in it moves to Main's message box).
            let thread = threads[index]
            if let key = thread.sessionKey, !key.isEmpty { threadRound.released.insert(key) }
            pushNotice("\u{201C}\(thread.title)\u{201D} is archived on the gateway. Find it under Archived threads.")
            return false
        case .keepLocal(let note, let retry):
            keepLocal(index, note: note, retry: retry)
            return retry
        }
    }

    func finishAdoptionIfDone() {
        if threadRound.adoption.complete, !threadFlags.adopted {
            threadFlags.adopted = true
            saveThreadFlags()
        }
    }

    /// Marks a thread as kept on this device only, saying why once.
    func keepLocal(_ index: Int, note: String, retry: Bool) {
        let id = threads[index].id
        threads[index].localOnly = true
        threads[index].localRetry = retry
        threads[index].note = note
        if threads[index].notedLocal != note {
            threads[index].notedLocal = note
            withThread(id) { append(ChatItem(role: .notice, text: note)) }
        }
        // Changes made while it waited for the answer apply here now.
        applyDeferredLocally(id)
    }

    func localRef(_ thread: Conversation) -> LocalThreadRef {
        LocalThreadRef(
            id: thread.id, sessionKey: thread.sessionKey, origin: thread.origin, localOnly: thread.localOnly,
            retry: thread.localRetry)
    }
}
