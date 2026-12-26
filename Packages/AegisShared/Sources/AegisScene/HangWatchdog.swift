import AegisStacks
import Foundation

/// Says what the app was doing when it stopped answering.
///
/// A thread of its own asks the main thread to answer once a second. When
/// the main thread has not answered for `HangJudge.silence` seconds in a
/// row, the stack of every thread is written to a file in the app's own
/// folder (Application Support/Aegis/hangs), the main thread's first. The
/// file is there after a force quit, and reading it needs neither an
/// administrator nor a tool run while the app hangs. Still silent at twice
/// and four times that, the main thread's stack is added again with the
/// memory. If the main thread answers again, the file says after how long:
/// a long hitch, not a hang.
///
/// A report holds addresses, the names of the functions at them and the
/// names of threads. Nothing a person wrote or was sent, no ids.
///
/// Symbols are as the binary has them (Swift's are mangled: `swift
/// demangle` reads them); with the build's dSYM, `atos` gives lines from
/// the image and offset beside each.
public final class HangWatchdog: @unchecked Sendable {
    public static let shared = HangWatchdog()

    /// Reports kept; the oldest go.
    static let kept = 10
    /// Frames of one thread, at most.
    static let depth = 256

    /// Where reports go, or nil where there is no Application Support
    /// folder.
    public static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Aegis/hangs", isDirectory: true)
    }

    private let lock = NSLock()
    private var running = false
    /// Whether the main thread answered the last time it was asked.
    private var answered = true
    private var mainThread: mach_port_t = 0

    /// Starts watching. Call on the main thread. Does nothing a second
    /// time, with no folder to write to, or under test.
    public func start(
        directory: URL? = HangWatchdog.defaultDirectory, interval: TimeInterval = 1,
        underTest: Bool = NSClassFromString("XCTestCase") != nil
    ) {
        guard !underTest, let directory else { return }
        watch(directory: directory, interval: interval, silence: HangJudge.silence)
    }

    /// As `start`, whatever the surroundings: what the tests call.
    func watch(directory: URL, interval: TimeInterval, silence: Int) {
        lock.lock()
        let already = running
        running = true
        answered = true
        lock.unlock()
        guard !already else { return }
        // The main thread's port, held for as long as the app runs.
        let main = Thread.isMainThread ? mach_thread_self() : DispatchQueue.main.sync { mach_thread_self() }
        lock.withLock { mainThread = main }
        let thread = Thread { [self] in
            var judge = HangJudge(silence: silence)
            var report: URL?
            while lock.withLock({ running }) {
                Thread.sleep(forTimeInterval: interval)
                let heard = lock.withLock { answered }
                switch judge.tick(answered: heard) {
                case .waiting:
                    break
                case .hung(let ticks):
                    report = Self.write(
                        Self.report(silent: Double(ticks) * interval, main: main), in: directory)
                case .still(let ticks):
                    if let report {
                        Self.append(Self.again(silent: Double(ticks) * interval, main: main), to: report)
                    }
                case .answered(let ticks):
                    if let report { Self.append("\nThe main thread answered again after about \(Int((Double(ticks) * interval).rounded())) seconds.\n", to: report) }
                    report = nil
                }
                // Asked again only once the last ask was answered: asks do
                // not pile up behind a main thread that is stuck.
                if heard {
                    lock.withLock { answered = false }
                    DispatchQueue.main.async { [self] in lock.withLock { answered = true } }
                }
            }
        }
        thread.name = "aegis.watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// Stops watching (the tests).
    func stop() {
        lock.withLock { running = false }
    }

    // MARK: The report

    /// One thread as read.
    struct ThreadStack {
        var name: String
        var isMain: Bool
        var frames: [UInt]
    }

    /// Every other thread of the process, the main thread first.
    static func stacks(main: mach_port_t) -> [ThreadStack] {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            let size = vm_size_t(MemoryLayout<thread_act_t>.stride * Int(count))
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), size)
        }
        let room = UnsafeMutablePointer<UInt>.allocate(capacity: depth)
        defer { room.deallocate() }
        var out: [ThreadStack] = []
        for index in 0..<Int(count) {
            let thread = list[index]
            // All the room is there before the thread is held still, and
            // nothing is made until it is let go (see AegisStacks).
            let got = Int(aegis_thread_frames(thread, room, Int32(depth)))
            guard got > 0 else { continue }
            let frames = Array(UnsafeBufferPointer(start: room, count: got))
            out.append(ThreadStack(name: name(of: thread), isMain: thread == main, frames: frames))
        }
        return out.filter(\.isMain) + out.filter { !$0.isMain }
    }

    private static func name(of thread: mach_port_t) -> String {
        guard let handle = pthread_from_mach_thread_np(thread) else { return "" }
        var buffer = [CChar](repeating: 0, count: 128)
        guard pthread_getname_np(handle, &buffer, buffer.count) == 0 else { return "" }
        return String(cString: buffer)
    }

    /// One frame as a line: the address, its image and the offset in it,
    /// and the nearest symbol.
    static func line(_ index: Int, _ address: UInt) -> String {
        var info = Dl_info()
        let hex = "0x" + String(address, radix: 16)
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else { return "\(index)  \(hex)" }
        let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
        let offset = info.dli_fbase.map { address - UInt(bitPattern: $0) } ?? 0
        var text = "\(index)  \(hex)  \(image) + \(offset)"
        if let symbol = info.dli_sname {
            let within = info.dli_saddr.map { address - UInt(bitPattern: $0) } ?? 0
            text += "  \(String(cString: symbol)) + \(within)"
        }
        return text
    }

    static func report(silent: Double, main: mach_port_t, now: Date = Date()) -> String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let threads = stacks(main: main)
        var text = "Aegis \(version) (\(build)), \(ISO8601DateFormatter().string(from: now))\n"
        text += "The main thread has not answered for \(Int(silent.rounded())) seconds.\n"
        if let megabytes = footprint() { text += "Memory: \(megabytes) MB\n" }
        text += "Threads read: \(threads.count)\n"
        let trail = HangTrail.shared.lines(now: now)
        if !trail.isEmpty { text += "\nBefore it (seconds before this report, newest last)\n" + trail.joined(separator: "\n") + "\n" }
        let drawn = HangTrail.shared.drawnLines(now: now)
        if !drawn.isEmpty {
            text += "\nViews drawn, each of the last \(HangTrail.drawnKept) seconds (oldest first)\n" + drawn.joined(separator: "\n") + "\n"
        }
        for thread in threads {
            let title = thread.isMain ? "main thread" : (thread.name.isEmpty ? "thread" : "thread \(thread.name)")
            text += "\n\(title)\n"
            for (index, frame) in thread.frames.enumerated() { text += line(index, frame) + "\n" }
        }
        return text
    }

    /// A later look at a main thread still silent: how long, the memory,
    /// and its stack again. Where it is now against the first stack says
    /// whether it is going round the same work or getting through it.
    static func again(silent: Double, main: mach_port_t) -> String {
        var text = "\nStill silent after \(Int(silent.rounded())) seconds."
        if let megabytes = footprint() { text += " Memory: \(megabytes) MB" }
        text += "\n"
        let drawn = HangTrail.shared.drawnLines()
        if !drawn.isEmpty { text += "\nViews drawn, each of the last \(HangTrail.drawnKept) seconds (oldest first)\n" + drawn.joined(separator: "\n") + "\n" }
        guard let thread = stacks(main: main).first(where: \.isMain) else { return text }
        text += "\nmain thread, again\n"
        for (index, frame) in thread.frames.enumerated() { text += line(index, frame) + "\n" }
        return text
    }

    /// The memory the system charges the app for, in megabytes.
    static func footprint() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int(info.phys_footprint / 1_048_576)
    }

    // MARK: Files

    static func fileName(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        return "hang-\(format.string(from: date)).txt"
    }

    /// Writes a report and drops the oldest past `kept`. Returns where it
    /// went, or nil when it could not be written.
    @discardableResult
    static func write(_ text: String, in directory: URL, now: Date = Date()) -> URL? {
        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(fileName(now))
            try text.write(to: url, atomically: true, encoding: .utf8)
            let reports = ((try? files.contentsOfDirectory(atPath: directory.path)) ?? [])
                .filter { $0.hasPrefix("hang-") && $0.hasSuffix(".txt") }.sorted()
            for old in reports.dropLast(kept) { try? files.removeItem(at: directory.appendingPathComponent(old)) }
            return url
        } catch {
            return nil
        }
    }

    private static func append(_ text: String, to url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}

/// What the app did last, for a hang report: the kinds of the last frames
/// from the gateway, a thread coming on screen, a page of history put in.
/// Kinds and counts only, as the rest of a report: nothing a person wrote
/// or was sent, no ids.
///
/// A hang depends on what came just before it (the conversation shown
/// while its history arrives, a reply streaming into it), and the stacks
/// do not say.
public final class HangTrail: @unchecked Sendable {
    public static let shared = HangTrail()
    /// Notes kept; the oldest go.
    static let kept = 80

    private let lock = NSLock()
    private var notes: [(at: Date, what: String, times: Int)] = []

    /// Records `what`. The same note again within a second counts up
    /// instead (a reply's pieces come dozens of times a second).
    public func note(_ what: String, now: Date = Date()) {
        lock.withLock {
            if let last = notes.last, last.what == what, now.timeIntervalSince(last.at) < 1 {
                notes[notes.count - 1].times += 1
                return
            }
            notes.append((now, what, 1))
            if notes.count > Self.kept { notes.removeFirst(notes.count - Self.kept) }
        }
    }

    func lines(now: Date = Date()) -> [String] {
        lock.withLock {
            notes.map { note in
                let ago = String(format: "%7.2f", now.timeIntervalSince(note.at))
                return "\(ago)  \(note.what)" + (note.times > 1 ? " x\(note.times)" : "")
            }
        }
    }

    func clear() {
        lock.withLock {
            notes = []
            drawnSeconds = []
        }
    }

    // MARK: Views drawn

    /// Seconds of drawing kept: a count per view for each.
    static let drawnKept = 6
    private var drawnSeconds: [(second: Int, counts: [String: Int])] = []

    /// A view's body was asked for. Counted per second, by kind of view:
    /// a freeze that lays the window out again and again shows here as the
    /// views drawn thousands of times, which the stacks (SwiftUI's own
    /// frames) do not name.
    public func drawn(_ view: StaticString, now: Date = Date()) {
        let second = Int(now.timeIntervalSinceReferenceDate)
        let name = "\(view)"
        lock.withLock {
            if drawnSeconds.last?.second != second {
                drawnSeconds.append((second, [:]))
                if drawnSeconds.count > Self.drawnKept { drawnSeconds.removeFirst(drawnSeconds.count - Self.drawnKept) }
            }
            drawnSeconds[drawnSeconds.count - 1].counts[name, default: 0] += 1
        }
    }

    /// One line per view: how often it was drawn in each of the last
    /// seconds (the oldest first), the most drawn first.
    func drawnLines(now: Date = Date()) -> [String] {
        let current = Int(now.timeIntervalSinceReferenceDate)
        return lock.withLock {
            // In steps, with their types written out: older compilers
            // (GitHub's) give up on it as one expression.
            typealias Drawn = (name: String, counts: [Int], total: Int)
            let first = current - Self.drawnKept + 1
            let seconds: [[String: Int]] = (first...current).map { (second: Int) -> [String: Int] in
                drawnSeconds.first { $0.second == second }?.counts ?? [:]
            }
            let names: Set<String> = Set(seconds.flatMap(\.keys))
            let drawn: [Drawn] = names.map { (name: String) -> Drawn in
                let counts: [Int] = seconds.map { $0[name] ?? 0 }
                return (name: name, counts: counts, total: counts.reduce(0, +))
            }
            let ordered: [Drawn] = drawn.sorted { (a: Drawn, b: Drawn) -> Bool in
                a.total == b.total ? a.name < b.name : a.total > b.total
            }
            return ordered.map { (view: Drawn) -> String in
                let columns: String = view.counts.map { String(format: "%6d", $0) }.joined()
                return columns + "  " + view.name
            }
        }
    }
}

/// Decides, one look at a time, whether the main thread hangs.
///
/// Looks are counted, not seconds: a Mac asleep or an app suspended stops
/// the watchdog's own thread too, and the long gap on the clock is then
/// not the main thread's doing.
struct HangJudge: Equatable {
    /// Looks in a row without an answer that make a hang: with a look a
    /// second, five seconds. A hitch of a second or two is not one.
    static let silence = 5

    enum Verdict: Equatable {
        case waiting
        /// Silent for this many looks: said once for each silence.
        case hung(Int)
        /// Still silent this many looks on: at twice and four times the
        /// silence, for a second and a third look at the main thread. One
        /// stack cannot tell a loop from a pass that is just long.
        case still(Int)
        /// Answered after a silence that was reported, this many looks long.
        case answered(Int)
    }

    var silence = HangJudge.silence
    private(set) var quiet = 0
    private(set) var reported = false

    mutating func tick(answered: Bool) -> Verdict {
        if answered {
            defer {
                quiet = 0
                reported = false
            }
            return reported ? .answered(quiet) : .waiting
        }
        quiet += 1
        if reported { return quiet == silence * 2 || quiet == silence * 4 ? .still(quiet) : .waiting }
        guard quiet >= silence else { return .waiting }
        reported = true
        return .hung(quiet)
    }
}
