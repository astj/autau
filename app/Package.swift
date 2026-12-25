// swift-tools-version: 6.0
// An iPad app around the editor, for working on it without a host. tools/run-ipad-app.sh builds and starts it.
import PackageDescription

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
        ]),
    ]
)
