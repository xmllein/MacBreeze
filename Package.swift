// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacBreeze",
    // The interface strings in the code are Simplified Chinese; other languages are
    // translated in Core/DesignKit/Resources/<language>.lproj.
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        // Core foundation libraries (analogous to Tencent/lemon-cleaner's QMCoreFunction)
        .library(name: "CoreKit", targets: ["CoreKit"]),
        .library(name: "XPCKit", targets: ["XPCKit"]),

        // Pluggable feature modules (analogous to localPod/* and exelban/stats Modules/*)
        .library(name: "MonitorKit", targets: ["MonitorKit"]),
        .library(name: "JunkCleanKit", targets: ["JunkCleanKit"]),
        .library(name: "UninstallerKit", targets: ["UninstallerKit"]),
        .library(name: "SpaceAnalyzerKit", targets: ["SpaceAnalyzerKit"]),
        .library(name: "LargeFileKit", targets: ["LargeFileKit"]),
        .library(name: "StartupKit", targets: ["StartupKit"]),
        .library(name: "DuplicateFileKit", targets: ["DuplicateFileKit"]),
        .library(name: "SimilarPhotoKit", targets: ["SimilarPhotoKit"]),
        .library(name: "PrivacyGuardKit", targets: ["PrivacyGuardKit"]),
        .library(name: "NetworkSpeedKit", targets: ["NetworkSpeedKit"]),

        // 3 decoupled executable processes
        .executable(name: "MenuBarAgent", targets: ["MenuBarAgent"]),
        .executable(name: "MainApp", targets: ["MainApp"]),
        .executable(name: "PrivilegedHelper", targets: ["PrivilegedHelper"]),
    ],
    targets: [
        // MARK: - Core
        .target(
            name: "CoreKit",
            path: "Core/CoreKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "DesignKit",
            path: "Core/DesignKit",
            // Localizable.strings / .stringsdict / Rules.strings for every process and module.
            // scripts/build_app.sh copies the .lproj folders into both apps' Contents/Resources,
            // where Text("…") and String(localized:) look them up in Bundle.main.
            resources: [
                .process("Resources")
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "XPCKit",
            path: "Core/XPCKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // MARK: - Feature Modules
        .target(
            name: "MonitorKit",
            dependencies: ["CoreKit"],
            path: "Modules/MonitorKit",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
            ]
        ),
        .target(
            name: "JunkCleanKit",
            dependencies: ["CoreKit", "XPCKit"],
            path: "Modules/JunkCleanKit",
            resources: [
                .copy("Resources/rules")
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "UninstallerKit",
            dependencies: ["CoreKit", "XPCKit"],
            path: "Modules/UninstallerKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "SpaceAnalyzerKit",
            dependencies: ["CoreKit"],
            path: "Modules/SpaceAnalyzerKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "LargeFileKit",
            dependencies: ["CoreKit"],
            path: "Modules/LargeFileKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "StartupKit",
            dependencies: ["CoreKit"],
            path: "Modules/StartupKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "DuplicateFileKit",
            dependencies: ["CoreKit"],
            path: "Modules/DuplicateFileKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "SimilarPhotoKit",
            dependencies: ["CoreKit"],
            path: "Modules/SimilarPhotoKit",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .target(
            name: "PrivacyGuardKit",
            dependencies: ["CoreKit"],
            path: "Modules/PrivacyGuardKit",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("AppKit"),
            ]
        ),
        .target(
            name: "NetworkSpeedKit",
            dependencies: ["CoreKit"],
            path: "Modules/NetworkSpeedKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // MARK: - Apps (3-Process Architecture)
        .executableTarget(
            name: "MenuBarAgent",
            dependencies: [
                "CoreKit",
                "DesignKit",
                "XPCKit",
                "MonitorKit",
                "JunkCleanKit",
                "UninstallerKit",
                "PrivacyGuardKit",
                "NetworkSpeedKit",
            ],
            path: "Apps/MenuBarAgent",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "MainApp",
            dependencies: [
                "CoreKit",
                "DesignKit",
                "XPCKit",
                "MonitorKit",
                "JunkCleanKit",
                "UninstallerKit",
                "SpaceAnalyzerKit",
                "LargeFileKit",
                "StartupKit",
                "DuplicateFileKit",
                "SimilarPhotoKit",
                "PrivacyGuardKit",
                "NetworkSpeedKit",
            ],
            path: "Apps/MainApp",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("QuickLookUI")
            ]
        ),
        .executableTarget(
            name: "PrivilegedHelper",
            dependencies: ["CoreKit", "XPCKit"],
            path: "Apps/PrivilegedHelper",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // MARK: - Unit Tests (Per-Module Isolation)
        .testTarget(
            name: "CoreKitTests",
            dependencies: ["CoreKit"],
            path: "Tests/CoreKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "XPCKitTests",
            dependencies: ["XPCKit"],
            path: "Tests/XPCKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MonitorKitTests",
            dependencies: ["MonitorKit"],
            path: "Tests/MonitorKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "JunkCleanKitTests",
            dependencies: ["CoreKit", "JunkCleanKit"],
            path: "Tests/JunkCleanKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "UninstallerKitTests",
            dependencies: ["CoreKit", "UninstallerKit"],
            path: "Tests/UninstallerKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SpaceAnalyzerKitTests",
            dependencies: ["CoreKit", "SpaceAnalyzerKit"],
            path: "Tests/SpaceAnalyzerKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LargeFileKitTests",
            dependencies: ["CoreKit", "LargeFileKit"],
            path: "Tests/LargeFileKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "StartupKitTests",
            dependencies: ["CoreKit", "StartupKit"],
            path: "Tests/StartupKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DuplicateFileKitTests",
            dependencies: ["CoreKit", "DuplicateFileKit"],
            path: "Tests/DuplicateFileKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SimilarPhotoKitTests",
            dependencies: ["CoreKit", "SimilarPhotoKit"],
            path: "Tests/SimilarPhotoKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PrivacyGuardKitTests",
            dependencies: ["CoreKit", "PrivacyGuardKit"],
            path: "Tests/PrivacyGuardKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "NetworkSpeedKitTests",
            dependencies: ["CoreKit", "NetworkSpeedKit"],
            path: "Tests/NetworkSpeedKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
