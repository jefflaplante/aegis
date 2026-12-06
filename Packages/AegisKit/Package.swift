// swift-tools-version: 5.9
import Foundation
import PackageDescription

// AegisCore: Foundation-only (wire protocol, scene model, reducers). Fast to test.
// AegisKit:  everything that needs Apple frameworks (network, voice, UI).
//
// TailscaleKit is not published as a Swift package. scripts/build-tailscalekit.sh
// builds it from source into Vendor/TailscaleKit.xcframework; when that exists it
// is linked as a binary target and the embedded tailnet is compiled in
// (`#if canImport(TailscaleKit)`). Without it the package still builds and the
// app says the tailnet is not in this build.
let vendoredTailscale = "Vendor/TailscaleKit.xcframework"
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let hasTailscale = FileManager.default.fileExists(atPath: packageRoot + "/" + vendoredTailscale)

var kitDependencies: [Target.Dependency] = ["AegisCore"]
var targets: [Target] = [
    .target(name: "AegisCore"),
    .testTarget(name: "AegisCoreTests", dependencies: ["AegisCore"]),
]
if hasTailscale {
    targets.append(.binaryTarget(name: "TailscaleKit", path: vendoredTailscale))
    kitDependencies.append("TailscaleKit")
}
targets.append(.target(name: "AegisKit", dependencies: kitDependencies))

let package = Package(
    name: "AegisKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "AegisCore", targets: ["AegisCore"]),
        .library(name: "AegisKit", targets: ["AegisKit"]),
    ],
    targets: targets,
    swiftLanguageVersions: [.v5]
)
