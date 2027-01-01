// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Aegis Health: training, nutrition and health on this iPhone alone, with
// the fuel, reps and vitals plugins inside the app. No gateway: it never
// links Packages/AegisKit or the tailnet (a test reads the imports).
//
// AegisHealth:   the app (root, settings, plugin surface, sample data).
// AegisPlugins:  the plugins' Go library called from Swift, off the main
//                thread. Built from Go/ by `make plugins`; without it the
//                package still compiles (`canImport(AegisPlugins)`), for a
//                checkout that cannot fetch the plugins.
let library = "Vendor/AegisPluginsGo.xcframework"
let hasPlugins = FileManager.default.fileExists(atPath: Context.packageDirectory + "/" + library)
let shared = ["AegisCore", "AegisDesign", "AegisScene", "AegisTraining", "AegisFood", "AegisFitness", "AegisSettings", "AegisBackup"]

let plugins: [Target] = hasPlugins ? [
    .binaryTarget(name: "AegisPluginsGo", path: library),
    // The C header of the library's exports. Go's resolver and certificate
    // checks need the system libraries.
    .target(name: "AegisPluginsC", dependencies: ["AegisPluginsGo"], linkerSettings: [
        .linkedLibrary("resolv"), .linkedFramework("CoreFoundation"), .linkedFramework("Security"),
    ]),
    .target(name: "AegisPlugins", dependencies: ["AegisPluginsC"]),
] : []

let package = Package(
    name: "AegisHealth",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "AegisHealth", targets: ["AegisHealth"])],
    dependencies: [.package(path: "../AegisShared")],
    targets: [
        .target(name: "AegisHealth", dependencies: shared.map { .product(name: $0, package: "AegisShared") }
            + (hasPlugins ? ["AegisPlugins"] : [])),
        .testTarget(name: "AegisHealthTests", dependencies: ["AegisHealth"]),
    ] + plugins,
    swiftLanguageVersions: [.v5]
)
