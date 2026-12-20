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
    url: "https://github.com/atacan/adblock-rust-for-swift/releases/download/0.0.4/CAdblockRust.xcframework.zip",
    checksum: "6b1375669d62f5aa36d71f8717ea9bd06f9d37d71c901d2e73ada83a7b81c206"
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
