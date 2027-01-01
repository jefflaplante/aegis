import AegisCore
import Foundation

extension BackupFile.Failure {
    /// In words the owner can use.
    public static func of(_ error: Error) -> BackupFile.Failure {
        switch error {
        case let known as BackupFile.Failure: return known
        case StoreFileError.newer: return .newer
        case StoreFileError.damaged: return .damaged
        case let error as CocoaError where error.code == .fileWriteOutOfSpace: return .noSpace
        default:
            let text = "\(error)"
            if text.contains(": use a newer ") { return .newer }
            if text.contains("malformed") || text.contains("not a database") || text.contains("not one of the stores") || text.contains("damaged") {
                return .damaged
            }
            return .other(text)
        }
    }
}

extension BackupFile {
    public static func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try work() }) }
        }
    }

    /// The file as it is now, brought here from wherever Files has it.
    public static func copy(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)")
                var refused: NSError?
                var result: Result<URL, Error> = .failure(CocoaError(.fileReadUnknown))
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &refused) { real in
                    result = Result { try FileManager.default.copyItem(at: real, to: copy); return copy }
                }
                done.resume(with: refused.map { .failure($0) } ?? result)
            }
        }
    }
}
