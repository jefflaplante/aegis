// swift-tools-version: 5.9
import Foundation
import PackageDescription

// AegisCore:     Foundation-only (wire protocol, scene model, reducers). Fast to test.
// AegisDesign:   palette and the avatar, shared by every app.
// AegisKit:      the Mac and iPhone client (network, voice, UI, watch relay).
// AegisWatchKit: the watch app, a remote for the iPhone app.
//
// TailscaleKit is not published as a Swift package. scripts/build-tailscalekit.sh
// builds it from source into Vendor/TailscaleKit.xcframework; when that exists it
// is linked as a binary target and the embedded tailnet is compiled in
// (`#if canImport(TailscaleKit)`). Without it the package still builds and the
// app says the tailnet is not in this build.
let vendoredTailscale = "Vendor/TailscaleKit.xcframework"
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let hasTailscale = FileManager.default.fileExists(atPath: packageRoot + "/" + vendoredTailscale)

var kitDependencies: [Target.Dependency] = ["AegisCore", "AegisDesign"]
var targets: [Target] = [
    .target(name: "AegisCore"),
    .target(name: "AegisDesign"),
    .target(name: "AegisWatchKit", dependencies: ["AegisCore", "AegisDesign"]),
    .testTarget(name: "AegisCoreTests", dependencies: ["AegisCore"]),
    .testTarget(name: "AegisDesignTests", dependencies: ["AegisDesign"]),
]
if hasTailscale {
    targets.append(.binaryTarget(name: "TailscaleKit", path: vendoredTailscale))
    kitDependencies.append("TailscaleKit")
}
targets.append(.target(name: "AegisKit", dependencies: kitDependencies))

// TailscaleKit itself needs macOS 15 and iOS 18.1, so a build that links it
// cannot run on anything older.
let platforms: [SupportedPlatform] = hasTailscale
    ? [.macOS("15.0"), .iOS("18.1"), .watchOS(.v10)]
    : [.macOS(.v14), .iOS(.v17), .watchOS(.v10)]

let package = Package(
    name: "AegisKit",
    platforms: platforms,
    products: [
        .library(name: "AegisCore", targets: ["AegisCore"]),
        .library(name: "AegisDesign", targets: ["AegisDesign"]),
        .library(name: "AegisKit", targets: ["AegisKit"]),
        .library(name: "AegisWatchKit", targets: ["AegisWatchKit"]),
    ],
    targets: targets,
    swiftLanguageVersions: [.v5]
)
