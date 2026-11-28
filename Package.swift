// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "TatamiLite",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(
      name: "TatamiLite",
      path: "Sources/TatamiLite",
      linkerSettings: [.linkedFramework("Carbon")]
    ),
    .testTarget(
      name: "TatamiLiteTests",
      dependencies: ["TatamiLite"],
      path: "Tests/TatamiLiteTests"
    ),
  ],
  // A single-threaded run-loop daemon: everything runs on the main thread.
  swiftLanguageModes: [.v5]
)
