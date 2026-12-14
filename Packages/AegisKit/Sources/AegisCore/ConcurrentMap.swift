import Foundation

extension Array where Element: Sendable {
    /// `transform` of every element, all running at once, with the results
    /// in the elements' order whichever finishes first. The first failure
    /// is thrown and the rest are cancelled.
    public func concurrentMap<Output: Sendable>(
        _ transform: @escaping @Sendable (Element) async throws -> Output
    ) async throws -> [Output] {
        guard count > 1 else {
            // One element (or none) needs no group.
            var results: [Output] = []
            for element in self { results.append(try await transform(element)) }
            return results
        }
        return try await withThrowingTaskGroup(of: (Int, Output).self) { group in
            for (index, element) in enumerated() {
                group.addTask { (index, try await transform(element)) }
            }
            var results = [Output?](repeating: nil, count: count)
            for try await (index, result) in group { results[index] = result }
            return results.compactMap { $0 }
        }
    }
}
