// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "autau",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AutauCore", targets: ["AutauCore"]),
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
        .executableTarget(name: "autau-cli", dependencies: ["AutauCore", "AutauTestKit"]),
        // Makes the voicebank and songs that tests use; none are in the repository.
        .target(name: "AutauTestKit", dependencies: ["AutauCore"]),
        .testTarget(name: "AutauCoreTests", dependencies: ["AutauCore", "AutauTestKit", "CRenderKernel"], resources: [.copy("Reference")]),
    ],
    cxxLanguageStandard: .cxx17
)
