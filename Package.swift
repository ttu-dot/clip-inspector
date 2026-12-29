// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "ClipInspector", platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "ClipInspector"),
    .testTarget(name: "ClipTests", dependencies: ["ClipInspector"]),
  ])
