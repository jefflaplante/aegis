import Foundation
import simd

/// The plan's frame is x north, y west, z up. The 3D scene's is X = x,
/// Y = height, Z = -y, metres in both.
public enum HouseFrame {
    public static func world(_ p: PlanPoint, _ z: Double) -> SIMD3<Float> {
        SIMD3(Float(p.x), Float(z), Float(-p.y))
    }
    public static func world(_ p: SIMD3<Double>) -> SIMD3<Float> {
        SIMD3(Float(p.x), Float(p.z), Float(-p.y))
    }
    public static func plan(_ w: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(w.x), Double(-w.z), Double(w.y))
    }
}
