// swift-tools-version: 5.10
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
  name: "AdblockWebViewApp",
  platforms: [.macOS(.v13)],
  dependencies: [
    .package(path: "../..")
  ],
  targets: [
    .executableTarget(
      name: "AdblockWebViewApp",
      dependencies: [
        .product(name: "AdblockRust", package: "adblock-rust-for-swift")
      ]
    )
  ]
)
