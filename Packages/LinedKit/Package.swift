// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LinedKit",
    platforms: [.iOS("27.0"), .macOS("15.0")],
    products: [
        .library(name: "LinedModel", targets: ["LinedModel"]),
        .library(name: "LinedStorage", targets: ["LinedStorage"]),
        .library(name: "LinedRendering", targets: ["LinedRendering"]),
        .library(name: "LinedLayout", targets: ["LinedLayout"]),
        .library(name: "LinedInk", targets: ["LinedInk"]),
        .library(name: "LinedAssistant", targets: ["LinedAssistant"]),
    ],
    targets: [
        .target(name: "LinedModel"),
        .target(name: "LinedStorage", dependencies: ["LinedModel"]),
        .target(name: "LinedRendering", dependencies: ["LinedModel"]),
        .target(name: "LinedLayout"),
        .target(name: "LinedInk", dependencies: ["LinedLayout"]),
        .target(name: "LinedAssistant"),
        .testTarget(name: "LinedModelTests", dependencies: ["LinedModel"]),
        .testTarget(name: "LinedStorageTests", dependencies: ["LinedStorage"]),
        .testTarget(name: "LinedRenderingTests", dependencies: ["LinedRendering"]),
        .testTarget(name: "LinedLayoutTests", dependencies: ["LinedLayout"]),
        .testTarget(name: "LinedInkTests", dependencies: ["LinedInk"]),
        .testTarget(name: "LinedAssistantTests", dependencies: ["LinedAssistant"]),
    ],
    swiftLanguageModes: [.v6]
)
