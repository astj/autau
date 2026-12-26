// swift-tools-version: 6.0
// An iPad app around the editor, for working on it without a host. tools/run-ipad-app.sh builds and starts it.
import Foundation
import PackageDescription

/// Whether Frameworks/ has what tools/fetch-hnsep.sh fetches, which WORLDLINE-R1.1 needs. The script that builds says so.
let hasOnnx = ProcessInfo.processInfo.environment["AUTAU_ONNX"] != nil
/// The same for tools/fetch-hifisampler.sh and Hifisampler, whose vocoder is not for commercial use.
let hasHifi = hasOnnx && ProcessInfo.processInfo.environment["AUTAU_HIFI"] != nil

/// The simulator takes entitlements from the executable instead of the signature.
func entitlements(_ file: String) -> [String] {
    ["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__entitlements", "-Xlinker", file]
}

let package = Package(
    name: "autau-app",
    platforms: [.iOS(.v16)],
    dependencies: [.package(name: "autau", path: "..")],
    targets: [
        // What runs on the audio thread, besides the kernel.
        .target(name: "CPlayer", dependencies: [.product(name: "CRenderKernel", package: "autau")],
                linkerSettings: [.linkedFramework("AudioToolbox")]),
        .executableTarget(name: "AutauApp", dependencies: [
            "CPlayer", .product(name: "AutauEditor", package: "autau"), .product(name: "AutauCore", package: "autau"),
            .product(name: "AutauTestKit", package: "autau"), "Networks",
        ], linkerSettings: [.unsafeFlags(entitlements("packaging/autau.entitlements"))]),
        // The Audio Unit, which the app has inside.
        .executableTarget(name: "AutauUnitExtension", dependencies: [
            .product(name: "AutauUnit", package: "autau"), .product(name: "AutauCore", package: "autau"), "Networks",
        ], linkerSettings: [
            .linkedFramework("CoreAudioKit"),
            .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"]
                + entitlements("packaging/autau.entitlements")),
        ]),
        // WORLDLINE-R1.1 and Hifisampler for both.
        .target(name: "Networks", dependencies: [.product(name: "AutauCore", package: "autau"), .product(name: "AutauEditor", package: "autau")]
            + (hasOnnx ? ["COnnxLinked", .product(name: "AutauOnnx", package: "autau")] : [])
            + (hasHifi ? [.product(name: "AutauHifi", package: "autau")] : []),
            swiftSettings: (hasOnnx ? [.define("HAS_ONNX")] : []) + (hasHifi ? [.define("HAS_HIFI")] : [])),
        // Stands in for a DAW, which the simulator has none of.
        .executableTarget(name: "AutauHost", dependencies: [], linkerSettings: [
            .linkedFramework("CoreAudioKit"), .unsafeFlags(entitlements("packaging/host.entitlements")),
        ]),
    ] + (hasOnnx ? [
        .target(name: "COnnxLinked", dependencies: ["onnxruntime"],
                linkerSettings: [.linkedFramework("CoreML"), .linkedFramework("Foundation"), .linkedLibrary("c++")]),
        .binaryTarget(name: "onnxruntime", path: "Frameworks/onnxruntime.xcframework"),
    ] : [])
)
