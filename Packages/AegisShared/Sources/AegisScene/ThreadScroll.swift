import SwiftUI

/// A conversation that rests at its end. What is short fills the space and
/// sits at the bottom of it: a thread that is scrolled to an end that is
/// not below the edge slides out of view when a card in it gets shorter.
public struct ThreadScroll<Follow: Equatable, Content: View>: View {
    private let follow: Follow
    private let typing: Bool
    private let content: Content

    /// `follow`: what moves the thread to its end when it changes.
    public init(follow: Follow, typing: Bool, @ViewBuilder content: () -> Content) {
        (self.follow, self.typing, self.content) = (follow, typing, content())
    }

    public var body: some View {
        GeometryReader { space in
            ScrollViewReader { reader in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 12) { content }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .bottomLeading)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChange(of: follow) { _, _ in reader.scrollTo("end", anchor: .bottom) }
                .onChange(of: typing) { _, _ in
                    // Once the keyboard has come or gone.
                    Task {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        withAnimation { reader.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
        }
    }
}
