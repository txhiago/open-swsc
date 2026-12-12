// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "open-swsc",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SWSCKit", targets: ["SWSCKit"]),
        .executable(name: "swsc-probe", targets: ["swsc-probe"]),
    ],
    targets: [
        .target(
            name: "SWSCKit",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .executableTarget(
            name: "swsc-probe",
            dependencies: ["SWSCKit"]
        ),
        .testTarget(
            name: "SWSCKitTests",
            dependencies: ["SWSCKit"]
        ),
    ]
)
