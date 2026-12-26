import XCTest
@testable import AegisCore

final class DiskCacheBudgetTests: XCTestCase {
    private func file(_ name: String, _ bytes: Int, _ age: TimeInterval) -> DiskCacheBudget.File {
        DiskCacheBudget.File(name: name, bytes: bytes, lastUsed: Date(timeIntervalSince1970: 1_000_000 - age))
    }

    func testNothingGoesWhileTheCapHolds() {
        XCTAssertEqual(DiskCacheBudget.evictions([], cap: 100), [])
        XCTAssertEqual(DiskCacheBudget.evictions([file("a", 60, 10), file("b", 40, 5)], cap: 100), [], "exactly at the cap")
    }

    func testTheLeastRecentlyUsedGoFirstDownToTheKeptShare() {
        let files = [file("new", 40, 1), file("old", 40, 30), file("older", 40, 60), file("mid", 40, 10)]
        // 160 bytes against a cap of 100: down to 80.
        XCTAssertEqual(DiskCacheBudget.evictions(files, cap: 100), ["older", "old"])
    }

    func testOneFileLargerThanTheCapGoes() {
        XCTAssertEqual(DiskCacheBudget.evictions([file("huge", 500, 1)], cap: 100), ["huge"])
    }

    func testFilesUsedAtTheSameMomentGoInNameOrder() {
        let files = [file("b", 60, 5), file("a", 60, 5), file("c", 60, 5)]
        XCTAssertEqual(DiskCacheBudget.evictions(files, cap: 100), ["a", "b"])
        XCTAssertEqual(DiskCacheBudget.evictions(files.reversed(), cap: 100), ["a", "b"])
    }

    func testAZeroCapKeepsNothing() {
        XCTAssertEqual(DiskCacheBudget.evictions([file("a", 1, 2), file("b", 1, 1)], cap: 0), ["a", "b"])
    }
}
