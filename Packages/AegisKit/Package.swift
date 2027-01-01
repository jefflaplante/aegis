// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Aegis Assistant: the Mac and iPhone client of a Conduit gateway (network,
// voice, UI, tailnet, watch relay). What it shares with Aegis Health is in
// Packages/AegisShared; it never links Packages/AegisHealth.
//
// TailscaleKit is not published as a Swift package. scripts/build-tailscalekit.sh
// builds it from source into Vendor/TailscaleKit.xcframework; when that exists it
// is linked as a binary target and the embedded tailnet is compiled in
// (`#if canImport(TailscaleKit)`). Without it the package still builds and the
// app says the tailnet is not in this build.
let vendoredTailscale = "Vendor/TailscaleKit.xcframework"
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let hasTailscale = FileManager.default.fileExists(atPath: packageRoot + "/" + vendoredTailscale)
// The framework may have been built for the Mac only (`make build` does
// that). The iPhone app then builds without the tailnet instead of failing
// to link a slice that is not there.
let tailscaleSlices = (try? FileManager.default.contentsOfDirectory(atPath: packageRoot + "/" + vendoredTailscale)) ?? []
let hasTailscaleForIOS = tailscaleSlices.contains { $0.hasPrefix("ios-") }

let shared = ["AegisCore", "AegisDesign", "AegisScene", "AegisTraining", "AegisFood", "AegisFitness", "AegisSettings", "AegisBackup", "AegisFocus", "AegisHouse"]
var kitDependencies: [Target.Dependency] = shared.map { .product(name: $0, package: "AegisShared") }
var targets: [Target] = []
if hasTailscale {
    targets.append(.binaryTarget(name: "TailscaleKit", path: vendoredTailscale))
    kitDependencies.append(hasTailscaleForIOS
        ? "TailscaleKit"
        : .target(name: "TailscaleKit", condition: .when(platforms: [.macOS])))
}
targets.append(.target(name: "AegisKit", dependencies: kitDependencies))
// The watch app's other half: the avatar, asking a question, the cameras.
// It records, so it is not in the module Aegis Health's watch app links.
targets.append(.target(name: "AegisWatchRemote", dependencies: ["AegisCore", "AegisDesign", "AegisWatchKit"].map {
    .product(name: $0, package: "AegisShared")
}))
targets.append(.testTarget(name: "AegisKitTests", dependencies: ["AegisKit"], resources: [.copy("Fixtures")]))

// TailscaleKit itself needs macOS 15.6 (its Mac target's own deployment
// target; linking it from an app that claims less is a linker warning and a
// possible crash on 15.0 to 15.5) and iOS 18.1, so a build that links it
// cannot run on anything older.
let platforms: [SupportedPlatform] = [
    hasTailscale ? .macOS("15.6") : .macOS(.v14),
    hasTailscaleForIOS ? .iOS("18.1") : .iOS(.v17),
    .watchOS(.v10),
]

let package = Package(
    name: "AegisKit",
    platforms: platforms,
    products: [
        .library(name: "AegisKit", targets: ["AegisKit"]),
        .library(name: "AegisWatchRemote", targets: ["AegisWatchRemote"]),
    ],
    dependencies: [.package(path: "../AegisShared")],
    targets: targets,
    swiftLanguageVersions: [.v5]
)
