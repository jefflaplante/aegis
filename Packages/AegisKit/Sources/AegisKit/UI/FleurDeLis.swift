import SwiftUI

/// A fleur-de-lis in outline: a pointed petal between two that curl
/// outwards, the band that holds them, and the foot.
struct FleurDeLisOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Drawn for the right half of a field of 100 by 110, and mirrored.
        func at(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (50 + (x - 50) * side) / 100 * rect.width, y: rect.minY + y / 110 * rect.height)
        }
        for s in [CGFloat(1), -1] {
            // Half of the petal in the middle.
            p.move(to: at(50, 0, s))
            p.addCurve(to: at(57, 66, s), control1: at(72, 26, s), control2: at(66, 44, s))
            // The petal at its side.
            p.move(to: at(62, 66, s))
            p.addCurve(to: at(88, 28, s), control1: at(64, 44, s), control2: at(74, 28, s))
            p.addCurve(to: at(88, 60, s), control1: at(104, 28, s), control2: at(104, 56, s))
            p.addCurve(to: at(82, 48, s), control1: at(80, 61, s), control2: at(78, 54, s))
            // Half of the foot.
            p.move(to: at(60, 78, s))
            p.addCurve(to: at(74, 92, s), control1: at(61, 86, s), control2: at(66, 92, s))
            p.move(to: at(55, 78, s))
            p.addCurve(to: at(50, 110, s), control1: at(57, 90, s), control2: at(55, 100, s))
        }
        let a = at(31, 66, 1), b = at(69, 78, 1)
        p.addRoundedRect(in: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), cornerSize: CGSize(width: (b.y - a.y) / 2, height: (b.y - a.y) / 2))
        return p
    }
}
