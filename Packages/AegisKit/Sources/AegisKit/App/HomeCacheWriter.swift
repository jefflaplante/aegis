import AegisCore
import AegisScene
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Keeps the cached home screen (`HomeCacheSnapshot`) in a file per
/// identity, in Application Support.
///
/// The home screen used to be encoded and written to the defaults on the
/// main thread for every op the gateway sent. Now a change only notes what
/// to write; the encoding and the write happen off the main thread once
/// the ops have paused (`HomeCacheTiming`), and at once when the app goes
/// to the background or quits.
@MainActor
final class HomeCacheWriter {
    /// Where the files are, or nil where there is no Application Support
    /// folder (nothing is kept then).
    nonisolated static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Aegis/home", isDirectory: true)
    }

    private let directory: URL?
    private let quiet: TimeInterval
    private let ceiling: TimeInterval
    /// Writes happen here, one after another in the order they were asked.
    private let queue = DispatchQueue(label: "aegis.home-cache", qos: .utility)
    /// What is waiting to be written, and since when.
    private var pending: (identity: String, snapshot: HomeCacheSnapshot, since: Date)?
    private var timer: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(
        directory: URL? = HomeCacheWriter.defaultDirectory, quiet: TimeInterval = HomeCacheTiming.quiet,
        ceiling: TimeInterval = HomeCacheTiming.ceiling, observesApp: Bool = true
    ) {
        self.directory = directory
        self.quiet = quiet
        self.ceiling = ceiling
        if observesApp { observeApp() }
    }

    // MARK: Writing

    /// The home screen of `identity` changed: `snapshot` is written once
    /// the changes pause.
    func schedule(_ snapshot: HomeCacheSnapshot, identity: String) {
        // Another identity's home screen still waiting goes out first.
        if let waiting = pending, waiting.identity != identity { write(wait: false) }
        let since = pending?.since ?? Date()
        pending = (identity, snapshot, since)
        let wait = HomeCacheTiming.wait(firstChange: since, now: Date(), quiet: quiet, ceiling: ceiling)
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.write(wait: false)
        }
    }

    /// Writes what is waiting and returns when it is on disk: the app is
    /// going to the background or quitting, or the file is about to be
    /// read.
    func flush() {
        write(wait: true)
    }

    private func write(wait: Bool) {
        timer?.cancel()
        timer = nil
        let snapshot = pending?.snapshot
        let url = pending.flatMap { fileURL($0.identity) }
        pending = nil
        let work: @Sendable () -> Void = {
            guard let snapshot, let url else { return }
            Self.store(snapshot, at: url)
        }
        if wait {
            // Also waits for a write handed over earlier.
            queue.sync(execute: work)
        } else if snapshot != nil {
            queue.async(execute: work)
        }
    }

    /// Forgets the home screen kept for `identity`.
    func clear(identity: String) {
        if pending?.identity == identity {
            timer?.cancel()
            timer = nil
            pending = nil
        }
        guard let url = fileURL(identity) else { return }
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Reading

    /// The home screen kept for `identity`. The first time after the
    /// update that moved it out of the defaults, it is read from the two
    /// values it used to be in (`legacyWidgets`, `legacyPages`: their
    /// keys), written to its file, and the values are removed.
    func load(
        identity: String, defaults: UserDefaults = .standard, legacyWidgets: String, legacyPages: String,
        moving: Bool = true
    ) -> HomeCacheSnapshot? {
        flush()
        let url = fileURL(identity)
        if let url, let data = try? Data(contentsOf: url), let snapshot = HomeCacheSnapshot.decode(data) {
            if moving {
                defaults.removeObject(forKey: legacyWidgets)
                defaults.removeObject(forKey: legacyPages)
            }
            return snapshot
        }
        guard let old = HomeCacheSnapshot.legacy(
            widgets: defaults.data(forKey: legacyWidgets), pages: defaults.data(forKey: legacyPages)) else { return nil }
        // The old values go only once the file holds them. `moving` is
        // false for a launch that only shows the demo: it leaves what the
        // real identity kept exactly as it found it.
        if moving, let url, Self.store(old, at: url) {
            defaults.removeObject(forKey: legacyWidgets)
            defaults.removeObject(forKey: legacyPages)
        }
        return old
    }

    /// The owner's home screen follows the owner to a new identity
    /// (`carryOwnerState`): `from`'s file is copied to `to`.
    func carry(from: String, to: String) {
        flush()
        guard let source = fileURL(from), let target = fileURL(to),
              let data = try? Data(contentsOf: source) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target, options: .atomic)
    }

    // MARK: Files

    private func fileURL(_ identity: String) -> URL? {
        // The identity becomes a file name: only its own shape.
        guard let directory, IdentityScope.isFileName(identity) else { return nil }
        return directory.appendingPathComponent("\(identity).json", isDirectory: false)
    }

    @discardableResult
    private nonisolated static func store(_ snapshot: HomeCacheSnapshot, at url: URL) -> Bool {
        let writing = Perf.begin(.homeCacheWrite)
        guard let data = snapshot.encoded() else {
            Perf.end(writing, measured: false)
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            Perf.end(writing, size: data.count)
            return true
        } catch {
            Perf.end(writing, measured: false)
            return false
        }
    }

    // MARK: Going away

    /// A second of ops not yet written must not be lost with the app.
    private func observeApp() {
        #if os(macOS)
        let names = [NSApplication.willTerminateNotification, NSApplication.didResignActiveNotification]
        #else
        let names = [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification]
        #endif
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flush() }
            })
        }
    }
}
