// swift-tools-version:5.10
import PackageDescription

// Sidechain — native macOS (SwiftUI) lighting console for DMX lights on a USB (Open DMX) cable,
// synchronised with Ableton Link (official SDK, GPLv2+, see README).
//
// Module layers (lower layers never import higher ones):
//   SidechainOutput, SidechainTempo   Foundation-only leaves: DMX output, tempo maths
//   SidechainCore                     fixtures, patch, scenes, choreography, sequencer (uses SidechainOutput addresses)
//   SidechainControl                  Stream Deck: reports, key layout and key faces
//   SidechainEngine                   30 Hz engine, persisted configuration
//   SidechainApp                      SwiftUI app (executable "Sidechain")
// Their sources are in Sources/Output, Tempo, Core, Control, Engine and App.

// Complete data-race checking for the library modules. CI fails on any compiler warning from
// these targets (see .github/workflows/ci.yml), so a concurrency diagnostic cannot slip in.
let strictConcurrency: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "Sidechain",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Sidechain", targets: ["SidechainApp"]),
        .library(name: "SidechainEngine", targets: ["SidechainEngine"]),
    ],
    targets: [
        // Thin C bridge over the official Ableton Link C++ SDK (header-only + standalone ASIO).
        .target(
            name: "LinkBridge",
            path: "Sources/LinkBridge",
            cxxSettings: [
                .headerSearchPath("../../Vendor/link/include"),
                .headerSearchPath("../../Vendor/link/modules/asio-standalone/asio/include"),
                .define("LINK_PLATFORM_MACOSX", to: "1"),
                .define("ASIO_STANDALONE", to: "1"),
                .define("ASIO_NO_DEPRECATED", to: "1"),
            ]
        ),
        .target(name: "SidechainOutput", path: "Sources/Output", swiftSettings: strictConcurrency),
        .target(name: "SidechainTempo", path: "Sources/Tempo", swiftSettings: strictConcurrency),
        .target(name: "SidechainCore", dependencies: ["SidechainOutput"], path: "Sources/Core", swiftSettings: strictConcurrency),
        .target(name: "SidechainControl", dependencies: ["SidechainCore"], path: "Sources/Control", swiftSettings: strictConcurrency),
        .target(
            name: "SidechainEngine",
            dependencies: ["SidechainCore", "SidechainOutput", "SidechainTempo", "SidechainControl"],
            path: "Sources/Engine",
            swiftSettings: strictConcurrency
        ),
        .executableTarget(
            name: "SidechainApp",
            dependencies: ["SidechainEngine", "SidechainCore", "SidechainOutput", "SidechainTempo", "SidechainControl", "LinkBridge"],
            path: "Sources/App"
        ),
        .testTarget(
            name: "SidechainTests",
            dependencies: ["SidechainEngine", "SidechainCore", "SidechainOutput", "SidechainTempo", "SidechainControl", "LinkBridge"],
            path: "Tests/SidechainTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
