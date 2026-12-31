// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glide",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "GlideCore", targets: ["GlideCore"]),
        .library(name: "GlideDiagnostics", targets: ["GlideDiagnostics"]),
        .library(name: "GlideSecurity", targets: ["GlideSecurity"]),
        .library(name: "GlideMemory", targets: ["GlideMemory"]),
        .library(name: "GlideModels", targets: ["GlideModels"]),
        .library(name: "GlideVoice", targets: ["GlideVoice"]),
        .library(name: "GlideAccessibility", targets: ["GlideAccessibility"]),
        .library(name: "GlidePerception", targets: ["GlidePerception"]),
        .library(name: "GlideConnectors", targets: ["GlideConnectors"]),
        .library(name: "GlidePlugins", targets: ["GlidePlugins"]),
        .library(name: "GlidePlanner", targets: ["GlidePlanner"]),
        .library(name: "GlideExecutor", targets: ["GlideExecutor"]),
        .library(name: "GlideWorkflows", targets: ["GlideWorkflows"]),
        .library(name: "GlideScheduler", targets: ["GlideScheduler"]),
        .library(name: "GlideUI", targets: ["GlideUI"]),
        .executable(name: "glide", targets: ["GlideCLI"]),
        .executable(name: "GlideApp", targets: ["GlideApp"]),
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            path: "packages/CSQLite",
            pkgConfig: "sqlite3",
            providers: [
                .apt(["libsqlite3-dev"]),
                .brew(["sqlite"])
            ]
        ),
        .target(
            name: "GlideCore",
            dependencies: ["CSQLite"],
            path: "packages/GlideCore/Sources"
        ),
        .target(
            name: "GlideDiagnostics",
            dependencies: ["GlideCore"],
            path: "packages/GlideDiagnostics/Sources"
        ),
        .target(
            name: "GlideSecurity",
            dependencies: ["GlideCore"],
            path: "packages/GlideSecurity/Sources"
        ),
        .target(
            name: "GlideMemory",
            dependencies: ["GlideCore", "GlideSecurity"],
            path: "packages/GlideMemory/Sources"
        ),
        .target(
            name: "GlideModels",
            dependencies: ["GlideCore", "GlideSecurity"],
            path: "packages/GlideModels/Sources"
        ),
        .target(
            name: "GlideVoice",
            dependencies: ["GlideCore"],
            path: "packages/GlideVoice/Sources"
        ),
        .target(
            name: "GlideAccessibility",
            dependencies: ["GlideCore"],
            path: "packages/GlideAccessibility/Sources"
        ),
        .target(
            name: "GlidePerception",
            dependencies: ["GlideCore", "GlideAccessibility"],
            path: "packages/GlidePerception/Sources"
        ),
        .target(
            name: "GlideConnectors",
            dependencies: ["GlideCore", "GlideSecurity", "GlideAccessibility"],
            path: "packages/GlideConnectors/Sources"
        ),
        .target(
            name: "GlidePlugins",
            dependencies: ["GlideCore", "GlideSecurity"],
            path: "packages/GlidePlugins/Sources"
        ),
        .target(
            name: "GlidePlanner",
            dependencies: ["GlideCore", "GlideModels", "GlideMemory", "GlideSecurity"],
            path: "packages/GlidePlanner/Sources"
        ),
        .target(
            name: "GlideExecutor",
            dependencies: [
                "GlideCore", "GlideSecurity", "GlideMemory",
                "GlideConnectors", "GlideAccessibility", "GlidePerception",
                "GlidePlugins", "GlidePlanner", "GlideDiagnostics"
            ],
            path: "packages/GlideExecutor/Sources"
        ),
        .target(
            name: "GlideWorkflows",
            dependencies: ["GlideCore", "GlidePlanner", "GlideExecutor", "GlideMemory", "GlideSecurity"],
            path: "packages/GlideWorkflows/Sources"
        ),
        .target(
            name: "GlideScheduler",
            dependencies: ["GlideCore", "GlideWorkflows", "GlideMemory"],
            path: "packages/GlideScheduler/Sources"
        ),
        .target(
            name: "GlideUI",
            dependencies: [
                "GlideCore", "GlideSecurity", "GlideMemory", "GlideModels",
                "GlideVoice", "GlidePlanner", "GlideExecutor", "GlideWorkflows",
                "GlideScheduler", "GlideDiagnostics", "GlidePerception", "GlidePlugins",
                "GlideConnectors", "GlideAccessibility"
            ],
            path: "packages/GlideUI/Sources"
        ),
        .executableTarget(
            name: "GlideCLI",
            dependencies: [
                "GlideCore", "GlideDiagnostics", "GlideSecurity", "GlideMemory",
                "GlideModels", "GlideVoice", "GlideAccessibility", "GlidePerception",
                "GlideConnectors", "GlidePlugins", "GlidePlanner", "GlideExecutor",
                "GlideWorkflows", "GlideScheduler", "GlideUI"
            ],
            path: "apps/cli/Sources"
        ),
        .executableTarget(
            name: "GlideApp",
            dependencies: [
                "GlideCore", "GlideDiagnostics", "GlideSecurity", "GlideMemory",
                "GlideModels", "GlideVoice", "GlideAccessibility", "GlidePerception",
                "GlideConnectors", "GlidePlugins", "GlidePlanner", "GlideExecutor",
                "GlideWorkflows", "GlideScheduler", "GlideUI"
            ],
            path: "apps/macos/Sources"
        ),
        .testTarget(
            name: "GlideTests",
            dependencies: [
                "GlideCore", "GlideDiagnostics", "GlideSecurity", "GlideMemory",
                "GlideModels", "GlideVoice", "GlideAccessibility", "GlidePerception",
                "GlideConnectors", "GlidePlugins", "GlidePlanner", "GlideExecutor",
                "GlideWorkflows", "GlideScheduler", "GlideUI"
            ],
            path: "tests/GlideTests"
        ),
    ]
)
