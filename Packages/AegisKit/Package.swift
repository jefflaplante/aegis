// swift-tools-version: 5.9
import Foundation
import PackageDescription

// AegisCore:     Foundation-only (wire protocol, scene model, reducers). Fast to test.
// AegisDesign:   palette and the avatar, shared by every app.
// AegisTraining: the gym logger (store, derived figures, screens). It knows
//                nothing of the gateway: AegisCore, AegisDesign and GRDB only
//                (a test reads its imports).
// AegisFood:     the food log (store, plate and copy logic, sync, screens).
//                The same rule as AegisTraining: it reaches the gateway
//                only through a protocol the app fills in.
// AegisFitness:  the fitness side of the app without the gateway: Apple
//                Health (reading, sync engine wiring, food writes), the
//                iPhone workout, the Home Screen widgets' files and the
//                food log's bridge. It sends nothing itself: the uploads
//                and syncs it starts go through protocols AegisKit fills in.
// AegisKit:      the Mac and iPhone client (network, voice, UI, watch relay).
// AegisPlugins:  fuel, reps and vitals inside the app (LocalPluginHost), with
//                the tailnet framework only (see below).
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
// The framework may have been built for the Mac only (`make build` does
// that). The iPhone app then builds without the tailnet instead of failing
// to link a slice that is not there.
let tailscaleSlices = (try? FileManager.default.contentsOfDirectory(atPath: packageRoot + "/" + vendoredTailscale)) ?? []
let hasTailscaleForIOS = tailscaleSlices.contains { $0.hasPrefix("ios-") }

var kitDependencies: [Target.Dependency] = ["AegisCore", "AegisDesign", "AegisTraining", "AegisFood", "AegisFitness"]
var fitnessDependencies: [Target.Dependency] = ["AegisCore", "AegisDesign", "AegisTraining", "AegisFood"]
var targets: [Target] = [
    .target(name: "AegisCore"),
    .target(name: "AegisDesign"),
    .target(name: "AegisWatchKit", dependencies: ["AegisCore", "AegisDesign"]),
    .testTarget(name: "AegisCoreTests", dependencies: ["AegisCore"], resources: [.copy("Fixtures")]),
    .testTarget(name: "AegisDesignTests", dependencies: ["AegisDesign"]),
    .target(
        name: "AegisTraining",
        dependencies: ["AegisCore", "AegisDesign", .product(name: "GRDB", package: "GRDB.swift")]),
    .testTarget(name: "AegisTrainingTests", dependencies: ["AegisTraining"]),
    .target(
        name: "AegisFood",
        dependencies: ["AegisCore", "AegisDesign", .product(name: "GRDB", package: "GRDB.swift")]),
    .testTarget(name: "AegisFoodTests", dependencies: ["AegisFood"]),
]
if hasTailscale {
    targets.append(.binaryTarget(name: "TailscaleKit", path: vendoredTailscale))
    let tailscale: Target.Dependency = hasTailscaleForIOS
        ? "TailscaleKit"
        : .target(name: "TailscaleKit", condition: .when(platforms: [.macOS]))
    kitDependencies.append(tailscale)
    // The plugins (fuel, reps, vitals) are Go in the same archive as the
    // tailnet (one Go runtime per process), so they come with the framework
    // and only with it: `#if canImport(AegisPlugins)`.
    targets.append(.target(name: "AegisPluginsC"))
    targets.append(.target(name: "AegisPlugins", dependencies: ["AegisPluginsC", tailscale]))
    let plugins: Target.Dependency = hasTailscaleForIOS
        ? "AegisPlugins"
        : .target(name: "AegisPlugins", condition: .when(platforms: [.macOS]))
    kitDependencies.append(plugins)
    fitnessDependencies.append(plugins)
}
targets.append(.target(name: "AegisFitness", dependencies: fitnessDependencies))
targets.append(.testTarget(name: "AegisFitnessTests", dependencies: ["AegisFitness"]))
// The stacks of this process's threads, for the hang watchdog. C: see its header.
targets.append(.target(name: "AegisStacks"))
kitDependencies.append("AegisStacks")
targets.append(.target(name: "AegisKit", dependencies: kitDependencies))
targets.append(.testTarget(name: "AegisKitTests", dependencies: ["AegisKit"]))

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
        .library(name: "AegisCore", targets: ["AegisCore"]),
        .library(name: "AegisDesign", targets: ["AegisDesign"]),
        .library(name: "AegisKit", targets: ["AegisKit"]),
        .library(name: "AegisWatchKit", targets: ["AegisWatchKit"]),
        .library(name: "AegisTraining", targets: ["AegisTraining"]),
        .library(name: "AegisFood", targets: ["AegisFood"]),
        .library(name: "AegisFitness", targets: ["AegisFitness"]),
    ],
    dependencies: [
        // SQLite for the training and food stores. One exact release, moved by hand.
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
    ],
    targets: targets,
    swiftLanguageVersions: [.v5]
)
