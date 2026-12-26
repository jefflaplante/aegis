import Foundation

/// Why a store's file from elsewhere (a backup) cannot be used.
public enum StoreFileError: Error, Equatable {
    /// SQLite finds it damaged, or it is no such store.
    case damaged
    /// Written by a newer version of the app than this.
    case newer
}
