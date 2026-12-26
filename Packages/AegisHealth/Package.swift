// swift-tools-version: 5.9
import PackageDescription

// Aegis Health: training, nutrition and health on this iPhone alone, with
// the fuel, reps and vitals plugins inside the app. No gateway: it never
// links Packages/AegisKit or the tailnet (a test reads the imports).
//
// AegisHealth:  the app (root, settings, plugin surface, sample data).
let shared = ["AegisCore", "AegisDesign", "AegisScene", "AegisTraining", "AegisFood", "AegisFitness"]

let package = Package(
    name: "AegisHealth",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "AegisHealth", targets: ["AegisHealth"])],
    dependencies: [.package(path: "../AegisShared")],
    targets: [
        .target(name: "AegisHealth", dependencies: shared.map { .product(name: $0, package: "AegisShared") }),
        .testTarget(name: "AegisHealthTests", dependencies: ["AegisHealth"]),
    ],
    swiftLanguageVersions: [.v5]
)
