// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Inquadra",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Inquadra", targets: ["Inquadra"])],
    targets: [
        .target(name: "InquadraCore"),
        .target(name: "InquadraCapture", dependencies: ["InquadraCore"]),
        .target(name: "InquadraStitch", dependencies: ["InquadraCore"]),
        .target(name: "InquadraEditor", dependencies: ["InquadraCore"]),
        .target(name: "InquadraLibrary", dependencies: ["InquadraCore"]),
        .executableTarget(name: "Inquadra",
                          dependencies: ["InquadraCore", "InquadraCapture", "InquadraStitch", "InquadraEditor", "InquadraLibrary"]),
        .testTarget(name: "CoreTests", dependencies: ["InquadraCore"]),
        .testTarget(name: "CaptureTests", dependencies: ["InquadraCapture", "InquadraCore"]),
        .testTarget(name: "StitchTests", dependencies: ["InquadraStitch", "InquadraCore"]),
        .testTarget(name: "EditorTests", dependencies: ["InquadraEditor", "InquadraCore"]),
        .testTarget(name: "LibraryTests", dependencies: ["InquadraLibrary", "InquadraCore"]),
    ],
    swiftLanguageModes: [.v5]
)
