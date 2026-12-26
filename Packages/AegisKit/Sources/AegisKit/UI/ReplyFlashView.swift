import AegisCore
import AegisScene
import SwiftUI

/// The window's edge lighting up when a reply arrives: once, in the accent
/// colour, for a reply; twice, in amber, for one that asks something.
/// Never takes a click.
struct ReplyFlashView: View {
    let flash: ReplyFlash
    @State private var glow = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = flash.kind == .question ? Theme.warn : Theme.accent
        Rectangle()
            .strokeBorder(color, lineWidth: flash.kind == .question ? 4 : 3)
            .blur(radius: 6)
            .overlay(Rectangle().strokeBorder(color.opacity(0.9), lineWidth: 1))
            .opacity(glow)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: flash.id) {
                let beats = flash.kind == .question && !reduceMotion ? 2 : 1
                for _ in 0..<beats {
                    withAnimation(.easeOut(duration: 0.12)) { glow = 1 }
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    withAnimation(.easeIn(duration: 0.55)) { glow = 0 }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                }
            }
    }
}
