// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Castor",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .executable(name: "castor", targets: ["CastorCLI"]),
        .library(name: "CastorProtocol", targets: ["CastorProtocol"]),
        .library(name: "CastorStore", targets: ["CastorStore"]),
        .library(name: "CastorAX", targets: ["CastorAX"]),
        .library(name: "CastorDaemon", targets: ["CastorDaemon"]),
        .library(name: "CastorMCP", targets: ["CastorMCP"]),
    ],
    targets: [
        .target(
            name: "CastorProtocol",
            dependencies: []
        ),
        .target(
            name: "CastorStore",
            dependencies: ["CastorProtocol"]
        ),
        .target(
            name: "CastorAX",
            dependencies: ["CastorProtocol"]
        ),
        .target(
            name: "CastorDaemon",
            dependencies: ["CastorProtocol", "CastorMCP"]
        ),
        .target(
            name: "CastorMCP",
            dependencies: ["CastorProtocol"]
        ),
        .target(
            name: "CastorUI",
            dependencies: ["CastorProtocol", "CastorAX", "CastorMCP"]
        ),
        .executableTarget(
            name: "CastorCLI",
            dependencies: [
                "CastorProtocol",
                "CastorStore",
                "CastorAX",
                "CastorDaemon",
                "CastorMCP",
                "CastorUI",
            ]
        ),
        .testTarget(
            name: "CastorProtocolTests",
            dependencies: ["CastorProtocol"]
        ),
        .testTarget(
            name: "CastorStoreTests",
            dependencies: ["CastorStore", "CastorProtocol"]
        ),
        .testTarget(
            name: "CastorAXTests",
            dependencies: ["CastorAX", "CastorProtocol"]
        ),
        .testTarget(
            name: "CastorDaemonTests",
            dependencies: ["CastorDaemon", "CastorStore", "CastorProtocol"]
        ),
        .testTarget(
            name: "CastorMCPTests",
            dependencies: ["CastorMCP", "CastorDaemon", "CastorStore", "CastorProtocol"]
        ),
        .testTarget(
            name: "CastorUITests",
            dependencies: ["CastorUI", "CastorProtocol"]
        ),
    ]
)
