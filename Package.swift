// swift-tools-version: 6.0
import Foundation
import PackageDescription

let cltFrameworksPath = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let cltUsrLibPath = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
let cltTestingPluginPath = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let useCLTTestingPaths = FileManager.default.fileExists(atPath: "\(cltFrameworksPath)/Testing.framework")

let testSwiftSettings: [SwiftSetting] = useCLTTestingPaths ? [
    .unsafeFlags([
        "-F", cltFrameworksPath,
        "-plugin-path", cltTestingPluginPath
    ])
] : []

let testLinkerSettings: [LinkerSetting] = useCLTTestingPaths ? [
    .unsafeFlags([
        "-F", cltFrameworksPath,
        "-L", cltUsrLibPath,
        "-Xlinker", "-rpath",
        "-Xlinker", cltFrameworksPath,
        "-Xlinker", "-rpath",
        "-Xlinker", cltUsrLibPath
    ])
] : []

let package = Package(
    name: "DevBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DevBarCore",
            targets: ["DevBarCore"]
        ),
        .executable(
            name: "DevBarApp",
            targets: ["DevBarApp"]
        )
    ],
    targets: [
        .target(
            name: "CProcSupport",
            path: "Sources/CProcSupport",
            publicHeadersPath: "include"
        ),
        .target(
            name: "DevBarCore",
            dependencies: ["CProcSupport"],
            path: "Sources/DevBarCore"
        ),
        .executableTarget(
            name: "DevBarApp",
            dependencies: ["DevBarCore"],
            path: "Sources/DevBarApp"
        ),
        .testTarget(
            name: "DevBarCoreTests",
            dependencies: ["DevBarCore"],
            path: "Tests/DevBarCoreTests",
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        )
    ]
)
