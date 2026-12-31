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
    url: "https://github.com/atacan/adblock-rust-for-swift/releases/download/0.1.0/CAdblockRust.xcframework.zip",
    checksum: "f07229f4197560d0cb852f1ccbaf3c6a879d2ad4c9876ca31e1b3ae8fd5509cd"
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
