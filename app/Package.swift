// swift-tools-version: 6.0
// An iPad app around the editor, for working on it without a host. tools/run-ipad-app.sh builds and starts it.
import Foundation
import PackageDescription

// Throwaway: ONNX Runtime in the app. "flags": the script says where it is; "target": Swift Package Manager finds it.
let probe = ProcessInfo.processInfo.environment["AUTAU_PROBE"]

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
            .product(name: "AutauTestKit", package: "autau"),
        ] + (probe == nil ? [] : ["COnnxProbe"]), swiftSettings: probe == nil ? [] : [.define("PROBE")],
            linkerSettings: [.unsafeFlags(entitlements("packaging/autau.entitlements"))]),
        // The Audio Unit, which the app has inside.
        .executableTarget(name: "AutauUnitExtension", dependencies: [.product(name: "AutauUnit", package: "autau")], linkerSettings: [
            .linkedFramework("CoreAudioKit"),
            .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"]
                + entitlements("packaging/autau.entitlements")),
        ]),
        // Stands in for a DAW, which the simulator has none of.
        .executableTarget(name: "AutauHost", dependencies: [], linkerSettings: [
            .linkedFramework("CoreAudioKit"), .unsafeFlags(entitlements("packaging/host.entitlements")),
        ]),
    ] + (probe == nil ? [] : [
        .target(name: "COnnxProbe", dependencies: probe == "target" ? ["onnxruntime"] : [],
                linkerSettings: [.linkedFramework("CoreML"), .linkedFramework("Foundation"), .linkedLibrary("c++")]),
    ]) + (probe == "target" ? [.binaryTarget(name: "onnxruntime", path: "Frameworks/onnxruntime.xcframework")] : [])
)
