// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "PureLearnBilibili",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PureLearnBilibili", targets: ["PureLearnBilibili"])
    ],
    targets: [
        .executableTarget(
            name: "PureLearnBilibili",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .unsafeFlags(["-Xfrontend", "-validate-tbd-against-ir=none"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Info.plist",
                ])
            ]
        )
    ]
)
