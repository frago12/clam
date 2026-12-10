// swift-tools-version: 6.4

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ApproachableConcurrency"),
    .enableUpcomingFeature("ExistentialAny"),
    .strictMemorySafety(),
    .treatAllWarnings(as: .error),
]

func module(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: dependencies, swiftSettings: swiftSettings)
}

let package = Package(
    name: "clam",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "clam",
            dependencies: [
                "Setup", "Session", "Proxy", "Check", "Update",
                "Policy", "Seatbelt", "ProxyContract",
                "Store", "Config", "Profiles", "Tools", "Git",
            ],
            resources: [.copy("share")],
            swiftSettings: swiftSettings,
        ),
        module("Setup", ["Git", "Tools", "Store", "Config"]),
        module("Session", ["Policy", "Seatbelt", "ProxyContract"]),
        module("Proxy", ["ProxyContract"]),
        module("Check", ["Session", "Policy", "ProxyContract"]),
        module("Update"),
        module("Policy", ["Config", "Profiles"]),
        module("Seatbelt", ["Policy"]),
        module("ProxyContract"),
        module("Store", ["Config"]),
        module("Config"),
        module("Profiles", ["Config"]),
        module("Tools"),
        module("Git"),
        .testTarget(
            name: "clamTests",
            dependencies: [
                "Setup", "Session", "Proxy", "Check", "Update",
                "Policy", "Seatbelt", "ProxyContract",
                "Store", "Config", "Profiles", "Tools", "Git",
            ],
            swiftSettings: swiftSettings,
        ),
    ]
)
