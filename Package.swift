// swift-tools-version: 5.10
// SPDX-License-Identifier: Apache-2.0

import Foundation
import PackageDescription

let cAdblockRustTarget: Target
if let localXCFrameworkPath = ProcessInfo.processInfo.environment["ADBLOCK_RUST_XCFRAMEWORK_PATH"] {
  cAdblockRustTarget = .binaryTarget(
    name: "CAdblockRust",
    path: localXCFrameworkPath
  )
} else {
  cAdblockRustTarget = .binaryTarget(
    name: "CAdblockRust",
    url: "https://github.com/atacan/adblock-rust-for-swift/releases/download/0.0.2/CAdblockRust.xcframework.zip",
    checksum: "00bf8f139f6ca97235f607207757e7579fc6af363bd8823f15340de1eca0ebbe"
  )
}

let package = Package(
  name: "AdblockRust",
  platforms: [
    .iOS(.v13),
    .macOS(.v11),
  ],
  products: [
    .library(name: "AdblockRust", targets: ["AdblockRust"])
  ],
  targets: [
    cAdblockRustTarget,
    .target(
      name: "AdblockRust",
      dependencies: ["CAdblockRust"]
    ),
    .testTarget(
      name: "AdblockRustTests",
      dependencies: ["AdblockRust"]
    )
  ]
)
