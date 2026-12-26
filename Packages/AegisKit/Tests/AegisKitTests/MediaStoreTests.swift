@testable import AegisScene
import XCTest
@testable import AegisCore
@testable import AegisKit

/// Counts the fetches a test's `MediaStore` made.
private actor FetchCount {
    private(set) var count = 0
    func add() { count += 1 }
}

private let pngHead: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

/// Bytes that read as a PNG, `size` long, ending in `mark`.
private func picture(_ mark: UInt8, size: Int = 64) -> Data {
    Data(pngHead + [UInt8](repeating: 0, count: max(0, size - pngHead.count - 1)) + [mark])
}

private let idA = String(repeating: "a", count: 32)
private let idB = String(repeating: "b", count: 32)
private let idC = String(repeating: "c", count: 32)

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("aegis-media-\(UUID().uuidString)", isDirectory: true)
}

final class MediaDiskCacheTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = temporaryFolder()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testAPictureIsReadBackForItsIdentityOnly() async {
        let cache = MediaDiskCache(root: root)
        await cache.write(picture(1), id: idA, scope: "one")
        let own = await cache.read(idA, scope: "one")
        XCTAssertEqual(own, picture(1))
        let other = await cache.read(idA, scope: "two")
        XCTAssertNil(other, "another identity has its own folder")
        let missing = await cache.read(idB, scope: "one")
        XCTAssertNil(missing)
    }

    func testOnlyAMediaIDAndAPlainIdentityBecomeAPath() async {
        let cache = MediaDiskCache(root: root)
        for id in ["../../escape", "short", String(repeating: "A", count: 32), idA + "/x", ""] {
            await cache.write(picture(1), id: id, scope: "one")
            let read = await cache.read(id, scope: "one")
            XCTAssertNil(read, id)
        }
        for scope in ["", "..", "a/b", "one two", ".hidden"] {
            await cache.write(picture(1), id: idA, scope: scope)
            let read = await cache.read(idA, scope: scope)
            XCTAssertNil(read, scope)
        }
        let size = await cache.size()
        XCTAssertEqual(size, 0, "nothing was written anywhere")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape").path))
    }

    func testAFileFromBeforeARefreshIsNotUsedUntilWrittenAgain() async throws {
        let cache = MediaDiskCache(root: root)
        await cache.write(picture(1), id: idA, scope: "one")
        try await Task.sleep(nanoseconds: 20_000_000)
        let refreshed = Date()
        let stale = await cache.read(idA, scope: "one", notBefore: refreshed)
        XCTAssertNil(stale)
        try await Task.sleep(nanoseconds: 20_000_000)
        await cache.write(picture(1), id: idA, scope: "one")
        let fresh = await cache.read(idA, scope: "one", notBefore: refreshed)
        XCTAssertEqual(fresh, picture(1))
    }

    func testPastTheCapTheLeastRecentlyUsedGo() async throws {
        let cache = MediaDiskCache(root: root, capBytes: 250)
        await cache.write(picture(1, size: 100), id: idA, scope: "one")
        try await Task.sleep(nanoseconds: 20_000_000)
        await cache.write(picture(2, size: 100), id: idB, scope: "two")
        try await Task.sleep(nanoseconds: 20_000_000)
        // Reading the first makes the second the one used longest ago.
        let touched = await cache.read(idA, scope: "one")
        XCTAssertNotNil(touched)
        try await Task.sleep(nanoseconds: 20_000_000)
        await cache.write(picture(3, size: 100), id: idC, scope: "one")
        let first = await cache.read(idA, scope: "one")
        let second = await cache.read(idB, scope: "two")
        let third = await cache.read(idC, scope: "one")
        XCTAssertNotNil(first)
        XCTAssertNil(second, "the cap is for every identity together")
        XCTAssertNotNil(third)
        let size = await cache.size()
        XCTAssertEqual(size, 200)
    }

    func testAPictureLargerThanTheCapIsNotKept() async {
        let cache = MediaDiskCache(root: root, capBytes: 50)
        await cache.write(picture(1, size: 100), id: idA, scope: "one")
        let read = await cache.read(idA, scope: "one")
        XCTAssertNil(read)
    }

    func testWritingAPictureAgainCountsItOnce() async {
        let cache = MediaDiskCache(root: root, capBytes: 250)
        for _ in 0..<5 { await cache.write(picture(1, size: 100), id: idA, scope: "one") }
        let read = await cache.read(idA, scope: "one")
        XCTAssertNotNil(read, "not evicted by its own rewrites")
    }
}

@MainActor
final class MediaStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = temporaryFolder()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Waits for the write that follows a fetch (it does not hold the
    /// picture back).
    private func waitForFile(_ cache: MediaDiskCache, _ id: String, scope: String) async throws {
        for _ in 0..<200 {
            if await cache.read(id, scope: scope) != nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the picture was not written to disk")
    }

    func testRequestsForOnePictureAtOnceShareOneFetch() async throws {
        let store = MediaStore(disk: nil)
        let fetches = FetchCount()
        let fetch: @Sendable () async throws -> MediaStore.Entry = {
            await fetches.add()
            try await Task.sleep(nanoseconds: 50_000_000)
            return (picture(1), "application/octet-stream")
        }
        async let first = store.load(idA, scope: "one", fetch: fetch)
        async let second = store.load(idA, scope: "one", fetch: fetch)
        async let third = store.load(idA, scope: "one", fetch: fetch)
        let all = try await [first, second, third]
        XCTAssertEqual(all.map(\.data), [picture(1), picture(1), picture(1)])
        XCTAssertEqual(all.map(\.mediaType), ["image/png", "image/png", "image/png"], "the bytes say what it is")
        let count = await fetches.count
        XCTAssertEqual(count, 1)
        // And afterwards it is in memory.
        _ = try await store.load(idA, scope: "one", fetch: fetch)
        let after = await fetches.count
        XCTAssertEqual(after, 1)
        XCTAssertEqual(store.cached(idA)?.data, picture(1))
    }

    func testAFailedFetchIsNotRememberedAndTheNextOneAsksAgain() async throws {
        let store = MediaStore(disk: nil)
        do {
            _ = try await store.load(idA, scope: "one") { throw MediaAPIError.notConnected }
            XCTFail("expected a failure")
        } catch {
            XCTAssertTrue(MediaRetry.worthwhile(after: error))
        }
        XCTAssertNil(store.cached(idA))
        let entry = try await store.load(idA, scope: "one") { (picture(2), "image/png") }
        XCTAssertEqual(entry.data, picture(2))
    }

    func testAPictureOnDiskNeedsNoFetchEvenWithoutAConnection() async throws {
        let disk = MediaDiskCache(root: root)
        let first = MediaStore(disk: disk)
        _ = try await first.load(idA, scope: "one") { (picture(1), "image/png") }
        try await waitForFile(disk, idA, scope: "one")
        // The next launch: nothing in memory, no connection yet.
        let second = MediaStore(disk: disk)
        let entry = try await second.load(idA, scope: "one") { throw MediaAPIError.notConnected }
        XCTAssertEqual(entry.data, picture(1))
        XCTAssertEqual(entry.mediaType, "image/png")
        // Another identity fetches for itself.
        do {
            _ = try await second.load(idB, scope: "two") { throw MediaAPIError.notConnected }
            XCTFail("expected a failure")
        } catch {}
        second.forget()
        do {
            _ = try await second.load(idA, scope: "two") { throw MediaAPIError.notConnected }
            XCTFail("another identity does not read the first one's pictures")
        } catch {}
    }

    func testRefreshingTheDisplayFetchesAgain() async throws {
        let disk = MediaDiskCache(root: root)
        let store = MediaStore(disk: disk)
        let fetches = FetchCount()
        let fetch: @Sendable () async throws -> MediaStore.Entry = {
            await fetches.add()
            return (picture(1), "image/png")
        }
        _ = try await store.load(idA, scope: "one", fetch: fetch)
        try await waitForFile(disk, idA, scope: "one")
        try await Task.sleep(nanoseconds: 20_000_000)
        store.refetch()
        XCTAssertNil(store.cached(idA))
        _ = try await store.load(idA, scope: "one", fetch: fetch)
        let count = await fetches.count
        XCTAssertEqual(count, 2, "not from memory and not from disk")
    }

    func testAPictureWhoseBytesDoNotSayWhatItIsStaysOffDisk() async throws {
        let disk = MediaDiskCache(root: root)
        let store = MediaStore(disk: disk)
        let entry = try await store.load(idA, scope: "one") { (Data("not a picture".utf8), "image/webp") }
        XCTAssertEqual(entry.mediaType, "image/webp", "the header is all there is")
        try await Task.sleep(nanoseconds: 50_000_000)
        let size = await disk.size()
        XCTAssertEqual(size, 0)
    }

    func testMemoryHoldsTheNewestFewDozen() async throws {
        let store = MediaStore(disk: nil)
        for index in 0...MediaStore.memoryLimit {
            let id = String(format: "%032x", index)
            _ = try await store.load(id, scope: "one") { (picture(UInt8(index)), "image/png") }
        }
        XCTAssertNil(store.cached(String(format: "%032x", 0)), "the oldest went")
        XCTAssertNotNil(store.cached(String(format: "%032x", 1)))
        XCTAssertNotNil(store.cached(String(format: "%032x", MediaStore.memoryLimit)))
    }
}
