// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "open-swsc",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SWSCKit", targets: ["SWSCKit"]),
        .library(name: "SWSCRuntime", targets: ["SWSCRuntime"]),
        .library(name: "OpenSWSCCore", targets: ["OpenSWSCCore"]),
        .executable(name: "swsc-probe", targets: ["swsc-probe"]),
        .executable(name: "OpenSWSC", targets: ["OpenSWSC"]),
    ],
    targets: [
        .target(
            name: "SWSCKit",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "SWSCRuntime",
            dependencies: ["SWSCKit"],
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .target(
            name: "OpenSWSCCore",
            dependencies: ["SWSCKit", "SWSCRuntime"]
        ),
        .executableTarget(
            name: "swsc-probe",
            dependencies: ["SWSCKit"]
        ),
        .executableTarget(
            name: "OpenSWSC",
            dependencies: ["SWSCKit", "SWSCRuntime", "OpenSWSCCore"]
        ),
        .testTarget(
            name: "SWSCKitTests",
            dependencies: ["SWSCKit"]
        ),
        .testTarget(
            name: "SWSCRuntimeTests",
            dependencies: ["SWSCRuntime", "SWSCKit"]
        ),
        .testTarget(
            name: "OpenSWSCCoreTests",
            dependencies: ["OpenSWSCCore", "SWSCRuntime", "SWSCKit"]
        ),
    ]
)
