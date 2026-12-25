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
    ],
    targets: [
        // Vendored engine code. See THIRD_PARTY_NOTICES.md for origins and local changes.
        .target(
            name: "CWorld",
            exclude: ["LICENSE.txt"]
        ),
        .target(
            name: "CPyin",
            exclude: ["libgvps/LICENSE"],
            cSettings: [.define("FP_TYPE", to: "double"), .headerSearchPath(".")]
        ),
        .target(
            name: "CWorldline",
            dependencies: ["CWorld", "CPyin"],
            exclude: ["LICENSE.txt"],
            cxxSettings: [.define("FP_TYPE", to: "double"), .headerSearchPath(".")]
        ),
        // What runs on the audio thread.
        .target(name: "CRenderKernel"),
        .target(name: "AutauCore", dependencies: ["CRenderKernel", "CWorldline", "Yams"]),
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
    ],
    cxxLanguageStandard: .cxx17
)
