import AegisCore
import Foundation

#if canImport(UserNotifications)
import UserNotifications
#endif

/// The client's side in the pane: a trainer's programme added or brought
/// up to date, and the files that go back.
extension TrainingModel {
    public func trainer(_ key: Data) -> TrainerLink? { trainers.first { $0.trainer == key } }

    /// Adds the trainer's programme that was opened, or the new version of
    /// it. `theirs`: the days changed on both sides that become theirs.
    @discardableResult
    func addFromTrainer(theirs: Set<String> = [], shares: Bool, placement: ProgrammeArrival.Placement) -> Bool {
        guard case .success(let programme)? = received,
              let arrival = TrainerArrival(programme, links: trainers, in: snapshot), arrival.fits(placement, in: snapshot)
        else { return false }
        if case .here = arrival.standing { return false }
        let made = arrival.records(theirs: theirs, shares: shares, placement: placement, in: snapshot, now: now())
        attempt("The programme") { try store.add(made.records, updates: made.updates, link: made.link, now: now()) }
        guard problem == nil else { return false }
        closeReceived()
        if route != .programme { open(.programme) }
        requestSync()
        return true
    }

    func save(_ link: TrainerLink) { attempt("The setting") { try store.save(link) } }

    /// The sessions of this trainer's programmes that ended since a file
    /// was last sent.
    func unshared(_ link: TrainerLink) -> Int {
        snapshot.sessions.filter { session in
            guard !session.deleted, let ended = session.ended, link.followed(routineID: session.routineID) != nil else { return false }
            return link.lastShared.map { ended > $0 } ?? true
        }.count
    }

    /// Makes the file to send. Each one has the next number, sent or not:
    /// the trainer's side goes by which is later.
    @discardableResult
    func progressFile(_ trainer: Data) -> ProgressMade? {
        progressMade = nil
        guard var link = self.trainer(trainer), let signer = link.signingKey, let client = link.client else { return nil }
        let report = link.report(snapshot, now: now())
        guard !report.sessions.isEmpty else { return nil }
        do {
            let data = try ProgressFile.seal(report, from: signer, to: link.trainer)
            // The one before it goes: nothing that was sent is kept.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Progress")
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("Progress \(client.code).\(ProgressMark.pathExtension)")
            try data.write(to: url, options: .atomic)
            link.files += 1
            save(link)
            progressMade = problem == nil ? ProgressMade(trainer: trainer, url: url, report: report) : nil
            return progressMade
        } catch {
            return nil
        }
    }

    /// The share sheet says a file was sent.
    func progressSent(_ trainer: Data) {
        guard var link = self.trainer(trainer) else { return }
        link.lastShared = now()
        save(link)
        remindOfProgress()
    }

    /// Sets the next reminder, or takes it away when there is nothing new.
    func remindOfProgress() {
        guard let reminder else { return }
        reminder.set(trainers.contains { $0.reminds && $0.shares && unshared($0) > 0 }, now: now())
    }
}

/// A progress file on its way out, and what it says.
struct ProgressMade: Equatable {
    var trainer: Data
    var url: URL
    var report: ProgressReport
}

/// The weekly reminder: a notification next Sunday evening, set while
/// there are sessions the trainer has not been sent.
@MainActor
final class ProgressReminder {
    static let identifier = "aegis.training.progress"

    /// The coming Sunday at six in the evening.
    nonisolated static func next(after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: 18, minute: 0, weekday: 1), matchingPolicy: .nextTime)
    }

    /// Asked when the switch is turned on, so that the question comes with
    /// its reason. False: notifications are off for the app.
    func allowed() async -> Bool {
        #if canImport(UserNotifications) && os(iOS)
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        #else
        return false
        #endif
    }

    func set(_ on: Bool, now: Date) {
        #if canImport(UserNotifications) && os(iOS)
        let center = UNUserNotificationCenter.current()
        guard on, let at = Self.next(after: now) else {
            return center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        }
        let content = UNMutableNotificationContent()
        content.title = "Share your progress"
        content.body = "There are sessions your trainer has not seen yet."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        center.add(UNNotificationRequest(
            identifier: Self.identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        #endif
    }
}
