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
    @Published private(set) var canWalk = false
    private var tag: String?

    func use(_ model: HouseModel, walks: Bool) {
        guard tag != model.fingerprint else { return }
        tag = model.fingerprint
        canWalk = false
        do {
            let made = try HouseStage(model)
            made.picture = { Self.picture($0) }
            stage = made
        } catch {
            (stage, failed) = (nil, true)
            return
        }
        guard walks else { return }
        Task { [weak self] in
            let walker = await Task.detached(priority: .utility) { HouseWalker(model) }.value
            guard let self, self.tag == model.fingerprint else { return }
            self.stage?.adopt(walker)
            self.canWalk = true
        }
    }

    private static func picture(_ look: HouseShow.Look) -> CGImage? {
        let r = ImageRenderer(content: HouseBadge(look: look, size: HouseBadge.size))
        r.scale = 4
        return r.cgImage
    }
}
#endif

/// A device's round mark.
struct HouseBadge: View {
    static let size: CGFloat = 34
    let look: HouseShow.Look
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: look.fill))
            Circle().strokeBorder(Color(hex: look.border), lineWidth: size * (look.heavy ? 0.08 : 0.045))
            Image(systemName: look.symbol)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.5, height: size * 0.5)
                .foregroundStyle(Color(hex: look.glyph))
        }
        .frame(width: size, height: size)
        .opacity(look.opacity)
    }
}
