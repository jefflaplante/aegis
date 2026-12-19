import Foundation

/// A record of what the home pager and the gestures around it did, kept on
/// the phone to find why a swipe between pages can stop part way: the
/// pager's scroll phases and offsets, and each window-level recognizer's
/// decisions (the conversation's edge strip, the page wheel).
///
/// Written to `Documents/pager-log.txt` in the app's container, newest at
/// the end; when it passes 256 KB the older half is dropped. Pull it with
///
///     xcrun devicectl device copy from --device <id> \
///       --domain-type appDataContainer --domain-identifier <bundle id> \
///       --source Documents/pager-log.txt --destination pager-log.txt
enum PagerLog {
    private static let queue = DispatchQueue(label: "dev.laplante.aegis.pager-log")
    private static let limit = 256 * 1024
    private static let url: URL? = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent("pager-log.txt")
    private static let clock: DateFormatter = {
        let format = DateFormatter()
        format.dateFormat = "HH:mm:ss.SSS"
        format.locale = Locale(identifier: "en_US_POSIX")
        return format
    }()
    /// Off under test and on the Mac.
    static let enabled: Bool = {
        #if os(iOS)
        return NSClassFromString("XCTestCase") == nil
        #else
        return false
        #endif
    }()

    static func note(_ line: @autoclosure () -> String) {
        guard enabled, let url else { return }
        let text = "\(clock.string(from: Date())) \(line())\n"
        queue.async {
            guard let data = text.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size > UInt64(limit) {
                    try? handle.close()
                    trim(url)
                    return note(String(text.dropLast()))
                }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// Keeps the newer half.
    private static func trim(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        var tail = data.suffix(limit / 2)
        if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) { tail = tail[(newline + 1)...] }
        try? Data(tail).write(to: url)
    }
}
