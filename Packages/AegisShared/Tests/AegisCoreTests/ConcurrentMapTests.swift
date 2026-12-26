import XCTest
@testable import AegisCore

final class ConcurrentMapTests: XCTestCase {
    func testResultsKeepTheOrderOfTheElements() async throws {
        // The first element takes longest.
        let doubled = try await [5, 4, 3, 2, 1].concurrentMap { value -> Int in
            try await Task.sleep(nanoseconds: UInt64(value) * 10_000_000)
            return value * 2
        }
        XCTAssertEqual(doubled, [10, 8, 6, 4, 2])
        let none = try await [Int]().concurrentMap { $0 }
        XCTAssertEqual(none, [])
        let one = try await [7].concurrentMap { $0 + 1 }
        XCTAssertEqual(one, [8])
    }

    func testTheyRunAtOnce() async throws {
        let started = Date()
        _ = try await Array(0..<6).concurrentMap { value -> Int in
            try await Task.sleep(nanoseconds: 100_000_000)
            return value
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.45, "six waits of 0.1 s, not one after another")
    }

    func testOneFailureFailsTheWhole() async {
        struct Refused: Error {}
        do {
            _ = try await [1, 2, 3].concurrentMap { value -> Int in
                if value == 2 { throw Refused() }
                try await Task.sleep(nanoseconds: 20_000_000)
                return value
            }
            XCTFail("expected a failure")
        } catch {
            XCTAssertTrue(error is Refused)
        }
    }
}
