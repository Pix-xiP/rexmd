// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "rexmd",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "rexmd", targets: ["rexmd"])
    ],
    targets: [
        .executableTarget(
            name: "rexmd",
            path: "Sources",
            resources: [
                .copy("Resources/marked.min.js"),
                .copy("Resources/highlight.js"),
                .copy("Resources/marked-LICENSE.md")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("JavaScriptCore")
            ]
        ),
        .testTarget(
            name: "RexmdTests",
            dependencies: ["rexmd"],
            path: "Tests",
            exclude: ["smoke.py"]
        )
    ]
)
