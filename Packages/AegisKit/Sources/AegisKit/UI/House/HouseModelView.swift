import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
#if canImport(RealityKit)

/// Keeps the stage of one house while a view shows it.
@available(macOS 15, iOS 18, *)
@MainActor
final class HouseStageHolder: ObservableObject {
    @Published private(set) var stage: HouseStage?
    @Published private(set) var failed = false
    private var tag: String?

    func use(_ model: HouseModel) {
        guard tag != model.fingerprint else { return }
        tag = model.fingerprint
        do {
            let made = try HouseStage(model)
            made.picture = { Self.picture($0) }
            stage = made
        } catch {
            (stage, failed) = (nil, true)
        }
    }

    private static func picture(_ look: HouseShow.Look) -> CGImage? {
        let r = ImageRenderer(content: HouseBadge(look: look, size: HouseBadge.size))
        r.scale = 4
        return r.cgImage
    }
}
#endif

/// A device's round mark, an icon or a point.
struct HouseBadge: View {
    static let size: CGFloat = 34
    let look: HouseShow.Look
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: look.fill))
            if look.symbol.isEmpty {
                // A point: a disc, or a ring; with a dot in it, an alarm.
                Circle().strokeBorder(Color(hex: look.border), lineWidth: size * 0.14)
                if look.heavy { Circle().fill(Color(hex: look.glyph)).frame(width: size * 0.42, height: size * 0.42) }
            } else {
                Circle().strokeBorder(Color(hex: look.border), lineWidth: size * (look.heavy ? 0.08 : 0.045))
                Image(systemName: look.symbol)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.5, height: size * 0.5)
                    .foregroundStyle(Color(hex: look.glyph))
            }
        }
        .frame(width: size, height: size)
        .opacity(look.opacity)
    }
}
