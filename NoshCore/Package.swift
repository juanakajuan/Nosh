// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "NoshCore",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [.library(name: "NoshCore", targets: ["NoshCore"])],
  targets: [
    .target(name: "NoshCore"),
    .testTarget(name: "NoshCoreTests", dependencies: ["NoshCore"]),
  ]
)
