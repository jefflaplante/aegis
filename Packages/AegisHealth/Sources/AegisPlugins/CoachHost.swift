import AegisPluginsC
import Foundation

/// The coach's conversations in the Go library (coach.go), called off the
/// main thread. Each answer is JSON; a failure is {"ok": false, "error"}.
/// They read the stores that `LocalPluginHost` opened.
public enum CoachHost {
    /// Concurrent: `next` holds a thread while it waits, beside the calls
    /// that end its waiting.
    private static let queue = DispatchQueue(label: "aegis.coach", qos: .userInitiated, attributes: .concurrent)

    public static func open(_ request: Data) async -> Data {
        let text = String(decoding: request, as: UTF8.self)
        return await run { coach_open(text) }
    }

    /// What the app has of the client a conversation is about.
    public static func tell(_ handle: Int64, client: Data) async -> Data {
        let text = String(decoding: client, as: UTF8.self)
        return await run { coach_client(handle, text) }
    }

    /// `photo` is a JPEG that goes with the message.
    public static func send(_ handle: Int64, text: String, photo: Data?, now: String) async -> Data {
        let encoded = photo?.base64EncodedString() ?? ""
        return await run { coach_send(handle, text, encoded, now) }
    }

    /// The next event, waiting up to `wait` seconds for one.
    public static func next(_ handle: Int64, wait: TimeInterval) async -> Data {
        await run { coach_next(handle, Int32(wait * 1000)) }
    }

    public static func decide(_ handle: Int64, item: String, accept: Bool) async -> Data {
        await run { coach_decide(handle, item, accept ? 1 : 0) }
    }

    public static func undo(_ handle: Int64, item: String) async -> Data {
        await run { coach_undo(handle, item) }
    }

    public static func stop(_ handle: Int64) async -> Data {
        await run { coach_stop(handle) }
    }

    public static func close(_ handle: Int64) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                coach_close(handle)
                done.resume()
            }
        }
    }

    public static func list(_ folder: String) async -> Data {
        await run { coach_list(folder) }
    }

    public static func delete(_ folder: String, id: String) async -> Data {
        await run { coach_delete(folder, id) }
    }

    public static func testKey(_ key: String, model: String, base: String) async -> Data {
        await run { coach_test_key(key, model, base) }
    }

    private static func run(_ work: @escaping @Sendable () -> UnsafeMutablePointer<CChar>?) async -> Data {
        await withCheckedContinuation { done in
            queue.async {
                guard let out = work() else { return done.resume(returning: Data(#"{"ok":false,"error":"no answer"}"#.utf8)) }
                defer { plugin_free(out) }
                done.resume(returning: Data(bytes: out, count: strlen(out)))
            }
        }
    }
}
