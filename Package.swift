// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Kwotabar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Kwotabar", targets: ["Kwotabar"])
    ],
    targets: [
        // Data layer: parsing, math, history, alert rules. No UI, fully unit-tested.
        .target(
            name: "KwotabarCore",
            path: "Sources/KwotabarCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // The menu bar app itself (AppKit + SwiftUI + WebKit).
        .executableTarget(
            name: "Kwotabar",
            dependencies: ["KwotabarCore"],
            path: "Sources/Kwotabar"
        ),
        .testTarget(
            name: "KwotabarCoreTests",
            dependencies: ["KwotabarCore"],
            path: "Tests/KwotabarCoreTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
