// swift-tools-version: 5.9
import PackageDescription

// What Aegis Assistant (Packages/AegisKit) and Aegis Health
// (Packages/AegisHealth) share. No Go library and no gateway: a test reads
// every import, so that each app links only its own Go library (two Go
// runtimes in one process are not supported).
//
// AegisCore:     Foundation-only (wire protocol, scene model, reducers). Fast to test.
// AegisDesign:   palette and the avatar, shared by every app.
// AegisScene:    the theme, the controls and the scene and tile renderer.
//                What needs an app's own connection (home devices, cameras)
//                the app registers (SceneNodeDrawing).
// AegisAnatomy:  how each standard exercise is done and what it works: the
//                moving figure (Metal) and the lit body. AegisTraining's.
//                Its data is a resource of the two iPhone apps, not of this
//                package: each widget extension would carry a copy.
// AegisTraining: the gym logger (store, derived figures, screens).
// AegisFood:     the food log (store, plate and copy logic, sync, screens).
//                Both know nothing of the gateway: AegisCore, AegisDesign
//                and GRDB only. They reach the other end of their sync
//                through a protocol the app fills in.
// AegisSettings: the settings panels both apps show (Training, Apple Health).
// AegisFitness:  Apple Health (reading, sync engine wiring, food writes),
//                the iPhone workout, the Home Screen widgets' files and the
//                food log's bridge. It sends nothing itself.
// AegisFocus:    the focus timer (engine, store, Live Activity). Aegis
//                Assistant's only; Aegis Health does not link it.
// AegisHouse:    a house plan as geometry: the parametric plan, its walls and
//                rooms as triangles, ways on foot, placed devices. Foundation
//                and simd only; it draws nothing.
// AegisWatchKit: the watch app.
// AegisStacks:   the stacks of this process's threads, for the hang
//                watchdog. C: see its header.
let grdb: Target.Dependency = .product(name: "GRDB", package: "GRDB.swift")

let package = Package(
    name: "AegisShared",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10)],
    products: [
        .library(name: "AegisCore", targets: ["AegisCore"]),
        .library(name: "AegisDesign", targets: ["AegisDesign"]),
        .library(name: "AegisScene", targets: ["AegisScene"]),
        .library(name: "AegisTraining", targets: ["AegisTraining"]),
        .library(name: "AegisFood", targets: ["AegisFood"]),
        .library(name: "AegisFitness", targets: ["AegisFitness"]),
        .library(name: "AegisSettings", targets: ["AegisSettings"]),
        .library(name: "AegisBackup", targets: ["AegisBackup"]),
        .library(name: "AegisFocus", targets: ["AegisFocus"]),
        .library(name: "AegisHouse", targets: ["AegisHouse"]),
        .library(name: "AegisWatchKit", targets: ["AegisWatchKit"]),
    ],
    dependencies: [
        // SQLite for the training and food stores. One exact release, moved by hand.
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "AegisCore"),
        .target(name: "AegisDesign"),
        .target(name: "AegisStacks"),
        .target(name: "AegisScene", dependencies: ["AegisCore", "AegisDesign", "AegisTraining", "AegisStacks"]),
        .target(name: "AegisAnatomy"),
        .target(name: "AegisTraining", dependencies: ["AegisAnatomy", "AegisCore", "AegisDesign", grdb]),
        .target(name: "AegisFood", dependencies: ["AegisCore", "AegisDesign", grdb]),
        .target(name: "AegisFitness", dependencies: ["AegisCore", "AegisDesign", "AegisTraining", "AegisFood"]),
        .target(name: "AegisSettings", dependencies: ["AegisCore", "AegisScene", "AegisTraining", "AegisFitness"]),
        .target(name: "AegisBackup", dependencies: ["AegisCore", "AegisDesign", "AegisScene", "AegisTraining"]),
        .target(name: "AegisFocus", dependencies: ["AegisDesign"]),
        .target(name: "AegisHouse"),
        .target(name: "AegisWatchKit", dependencies: ["AegisCore", "AegisDesign"]),
        .testTarget(name: "AegisCoreTests", dependencies: ["AegisCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "AegisDesignTests", dependencies: ["AegisDesign"]),
        .testTarget(name: "AegisSceneTests", dependencies: ["AegisScene"]),
        .testTarget(name: "AegisAnatomyTests", dependencies: ["AegisAnatomy"]),
        .testTarget(name: "AegisTrainingTests", dependencies: ["AegisTraining"]),
        .testTarget(name: "AegisFoodTests", dependencies: ["AegisFood"]),
        .testTarget(name: "AegisFitnessTests", dependencies: ["AegisFitness"]),
        .testTarget(name: "AegisBackupTests", dependencies: ["AegisBackup"]),
        .testTarget(name: "AegisHouseTests", dependencies: ["AegisHouse"]),
        .testTarget(name: "AegisFocusTests", dependencies: ["AegisFocus"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageVersions: [.v5]
)
