import SwiftUI

private struct HomePageInViewKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the home page a view is on is the one the pager shows (see
    /// `HomePages.shows`). The
    /// pager keeps the pages beside the one shown laid out, so the tiles of
    /// a page scrolled away have appeared like any other: work that repeats
    /// (a camera's pictures, an animation) asks this as well. True for the
    /// only page of a home screen and for anything not on a home page (the
    /// canvas, a sheet).
    public var homePageInView: Bool {
        get { self[HomePageInViewKey.self] }
        set { self[HomePageInViewKey.self] = newValue }
    }
}

/// Whether something on a home page would be lost if the page's views were:
/// a line typed and not sent, a row taken off a list that only this device
/// keeps, a split-flap board that has turned (it would turn, and sound,
/// again). Such a page stays built when it is far from the one shown.
public struct HomePageStaysKey: PreferenceKey {
    public static let defaultValue = false
    public static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }

    public init() {}
}

extension View {
    /// Keeps the home page this view is on built while `stays`.
    func keepsHomePage(_ stays: Bool) -> some View {
        transformPreference(HomePageStaysKey.self) { $0 = $0 || stays }
    }
}
