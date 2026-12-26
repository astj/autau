// swift-tools-version: 6.0
import Foundation
import PackageDescription

/// Whether the plugin gets Hifisampler, whose vocoder is not for commercial use. tools/build-component.sh says so when the
/// vocoder was fetched.
let hasHifi = ProcessInfo.processInfo.environment["AUTAU_HIFI"] != nil

let package = Package(
    name: "autau",
    // The editor also runs on an iPad, for working on it; see app/.
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "AutauCore", targets: ["AutauCore"]),
        // The executable of the component; tools/build-component.sh puts the bundle around it.
        .library(name: "AutauPlugin", type: .dynamic, targets: ["AutauPlugin"]),
        .executable(name: "autau-cli", targets: ["autau-cli"]),
        // For the package in app/.
        .library(name: "AutauEditor", targets: ["AutauEditor"]),
        .library(name: "AutauTestKit", targets: ["AutauTestKit"]),
        .library(name: "CRenderKernel", targets: ["CRenderKernel"]),
        .library(name: "AutauUnit", targets: ["AutauUnit"]),
        .library(name: "AutauOnnx", targets: ["AutauOnnx"]),
        .library(name: "AutauHifi", targets: ["AutauHifi"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams", from: "6.4.0"),
        // The synthesis engine of OpenUtau.
        .package(url: "https://github.com/astj/worldline-kit", revision: "ee61edaaf31a4eab39d1898579964756436402ee"),
        // The wavtools of OpenUtau's CLASSIC renderer, and Hifisampler.
        .package(url: "https://github.com/astj/ou-classic-kit", revision: "bec7293ec1220811c8cd7474d5276ff85512a0f6"),
    ],
    targets: [
        // What runs on the audio thread.
        .target(name: "CRenderKernel"),
        .target(name: "AutauCore", dependencies: ["CRenderKernel", .product(name: "COuWavtool", package: "ou-classic-kit"), .product(name: "CPhrase", package: "worldline-kit"), .product(name: "CSeparation", package: "worldline-kit"), .product(name: "CWorldline", package: "worldline-kit"), "Yams"]),
        // The song being edited, and the window. Builds without a Mac too, except for the views.
        .target(name: "AutauEditor", dependencies: ["AutauCore", "CRenderKernel"]),
        .testTarget(name: "AutauEditorTests", dependencies: ["AutauCore", "AutauEditor", "AutauTestKit"]),
        // The Audio Unit. Builds without a Mac too, except for the view.
        .target(
            name: "CAppleAudio",
            linkerSettings: [
                .linkedFramework("AudioToolbox", .when(platforms: [.macOS])),
                .linkedFramework("CoreFoundation", .when(platforms: [.macOS])),
                .linkedLibrary("Foundation", .when(platforms: [.linux])),
            ]
        ),
        .target(name: "CAudioUnit", dependencies: ["CAppleAudio", "CRenderKernel"]),
        .target(name: "AutauPlugin", dependencies: ["AutauCore", "AutauEditor", "AutauOnnx", "CAppleAudio", "CAudioUnit"]
            + (hasHifi ? ["AutauHifi"] : []), swiftSettings: hasHifi ? [.define("HAS_HIFI")] : []),
        // The Audio Unit of version 3, for an app extension; see app/. Empty where there is no Mac or iPad.
        .target(name: "CAudioUnitV3", dependencies: ["CRenderKernel"]),
        .target(name: "AutauUnit", dependencies: ["AutauCore", "AutauEditor", "CAudioUnitV3", "CRenderKernel"]),
        .testTarget(name: "AutauUnitTests", dependencies: ["AutauCore", "AutauEditor", "AutauTestKit", "AutauUnit"]),
        // The network of WORLDLINE-R1.1. ONNX Runtime itself is not included; whoever uses this brings it along.
        .target(name: "COnnxRuntime", linkerSettings: [.linkedLibrary("dl", .when(platforms: [.linux]))]),
        .target(name: "AutauOnnx", dependencies: ["AutauCore", "COnnxRuntime"]),
        // Another resampler for Classic, whose computation is Apache licensed code, so that it can be left out.
        .target(name: "AutauHifi", dependencies: ["AutauCore", .product(name: "COuHifisampler", package: "ou-classic-kit")]),
        .testTarget(name: "AutauHifiTests", dependencies: ["AutauCore", "AutauHifi", "AutauOnnx", "AutauTestKit"]),
        .executableTarget(name: "autau-cli", dependencies: ["AutauCore", "AutauHifi", "AutauOnnx", "AutauTestKit"]),
        // Makes the voicebank and songs that tests use; none are in the repository.
        .target(name: "AutauTestKit", dependencies: ["AutauCore"]),
        .testTarget(name: "AutauCoreTests", dependencies: ["AutauCore", "AutauOnnx", "AutauTestKit", "CRenderKernel"], resources: [.copy("Reference")]),
        // Stands in for a host.
        .target(name: "CAudioUnitHost", dependencies: ["CAppleAudio"]),
        .testTarget(name: "AutauPluginTests", dependencies: ["AutauEditor", "AutauPlugin", "AutauTestKit", "CAudioUnit", "CAudioUnitHost"]),
    ]
)
