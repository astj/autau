// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "autau",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AutauCore", targets: ["AutauCore"]),
        // The executable of the component; tools/build-component.sh puts the bundle around it.
        .library(name: "AutauPlugin", type: .dynamic, targets: ["AutauPlugin"]),
        .executable(name: "autau-cli", targets: ["autau-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams", from: "6.4.0"),
        // The synthesis engine of OpenUtau.
        .package(url: "https://github.com/astj/worldline-kit", revision: "79a8d18ba7974531333b07b8442d55bd841f1b82"),
    ],
    targets: [
        // What runs on the audio thread.
        .target(name: "CRenderKernel"),
        .target(name: "AutauCore", dependencies: ["CRenderKernel", .product(name: "CWorldline", package: "worldline-kit"), "Yams"]),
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
        .target(name: "AutauPlugin", dependencies: ["AutauCore", "CAppleAudio", "CAudioUnit"]),
        .executableTarget(name: "autau-cli", dependencies: ["AutauCore", "AutauTestKit"]),
        // Makes the voicebank and songs that tests use; none are in the repository.
        .target(name: "AutauTestKit", dependencies: ["AutauCore"]),
        .testTarget(name: "AutauCoreTests", dependencies: ["AutauCore", "AutauTestKit", "CRenderKernel"], resources: [.copy("Reference")]),
        // Stands in for a host.
        .target(name: "CAudioUnitHost", dependencies: ["CAppleAudio"]),
        .testTarget(name: "AutauPluginTests", dependencies: ["AutauPlugin", "AutauTestKit", "CAudioUnit", "CAudioUnitHost"]),
    ]
)
