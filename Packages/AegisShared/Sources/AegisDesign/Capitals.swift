extension StringProtocol {
    /// In capitals, for the small labels, except a word with a micro sign
    /// in it: its capital looks like an M, and 5 \u{B5}g would read as 5 MG.
    public var capitals: String {
        split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.contains(where: { $0 == "\u{B5}" || $0 == "\u{3BC}" }) ? String($0) : $0.uppercased() }
            .joined(separator: " ")
    }
}
