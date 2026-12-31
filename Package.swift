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
    url: "https://github.com/atacan/adblock-rust-for-swift/releases/download/0.2.0/CAdblockRust.xcframework.zip",
    checksum: "6c7a29720d109bb90cece1b1d6f9b72c23fc18933b1100911a449995ee7c259f"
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
