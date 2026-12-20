// swift-tools-version: 6.0
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
  name: "AdblockRustBenchmarks",
  platforms: [
    // package-benchmark requires macOS 13+, even though the library targets macOS 11.
    .macOS(.v13),
  ],
  dependencies: [
    .package(path: ".."),
    .package(url: "https://github.com/ordo-one/package-benchmark", from: "1.36.0"),
  ],
  targets: [
    .executableTarget(
      name: "AdblockRustBenchmarks",
      dependencies: [
        .product(name: "Benchmark", package: "package-benchmark"),
        .product(name: "AdblockRust", package: "adblock-rust-for-swift"),
      ],
      path: "Benchmarks",  // must live inside a folder named "Benchmarks" for the plugin
      plugins: [
        .plugin(name: "BenchmarkPlugin", package: "package-benchmark")
      ]
    )
  ]
)
