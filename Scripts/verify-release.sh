#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# verify-release.sh — validate that a published package tag resolves and works
# for a real remote SwiftPM consumer, with no local overrides.
#
# Usage: ./Scripts/verify-release.sh <version>   e.g. ./Scripts/verify-release.sh 0.0.3

set -euo pipefail

VERSION="${1:?Usage: $0 <version>}"
REPO_URL="https://github.com/atacan/adblock-rust-for-swift.git"

TAG_SHA="$(git ls-remote origin "refs/tags/${VERSION}" | awk '{print $1}')"
if [[ -z "$TAG_SHA" ]]; then
  echo "ERROR: tag ${VERSION} not found on origin" >&2
  exit 1
fi

WORKDIR="$(mktemp -d)/verify-${VERSION}"
mkdir -p "$WORKDIR"
trap 'rm -rf "$(dirname "$WORKDIR")"' EXIT

cat > "$WORKDIR/Package.swift" <<EOF
// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "VerifyRelease",
  platforms: [.macOS(.v11)],
  dependencies: [
    .package(url: "${REPO_URL}", exact: "${VERSION}")
  ],
  targets: [
    .executableTarget(name: "App", dependencies: [.product(name: "AdblockRust", package: "adblock-rust-for-swift")]),
    .testTarget(name: "SmokeTests", dependencies: [.product(name: "AdblockRust", package: "adblock-rust-for-swift")]),
  ]
)
EOF

mkdir -p "$WORKDIR/Sources/App" "$WORKDIR/Tests/SmokeTests"

cat > "$WORKDIR/Sources/App/main.swift" <<'EOF'
import AdblockRust
import Foundation

let engine = try AdblockEngine(rules: "||ads.example.com^\n@@||good.example.com^")
let blocked = engine.match(url: "https://ads.example.com/ad.js",
                          hostname: "ads.example.com",
                          sourceHostname: "news.example.com",
                          resourceType: .script,
                          thirdParty: true).matched
precondition(blocked, "expected ads.example.com/ad.js to be blocked")
let allowed = !engine.shouldBlock(
  requestURL: URL(string: "https://good.example.com/x.js")!,
  sourceURL: URL(string: "https://news.example.com/")!,
  resourceType: .script)
precondition(allowed, "expected good.example.com to be excepted")
let data = try engine.serialize()
let restored = try AdblockEngine(serializedData: data)
precondition(restored.match(url: "https://ads.example.com/ad.js",
                            hostname: "ads.example.com",
                            sourceHostname: "news.example.com",
                            resourceType: .script,
                            thirdParty: true).matched,
             "deserialized engine must still block")
print("smoke OK")
EOF

cat > "$WORKDIR/Tests/SmokeTests/SmokeTests.swift" <<'EOF'
import XCTest
@testable import AdblockRust

final class SmokeTests: XCTestCase {
  func testRoundTrip() throws {
    let engine = try AdblockEngine(rules: "||ads.example.com^")
    XCTAssertTrue(engine.match(url: "https://ads.example.com/a.js",
                               hostname: "ads.example.com",
                               sourceHostname: "example.org",
                               resourceType: .script,
                               thirdParty: true).matched)
    let data = try engine.serialize()
    let restored = try AdblockEngine(serializedData: data)
    XCTAssertTrue(restored.match(url: "https://ads.example.com/a.js",
                                 hostname: "ads.example.com",
                                 sourceHostname: "example.org",
                                 resourceType: .script,
                                 thirdParty: true).matched)
  }
}
EOF

echo "== resolving ${VERSION} (tag SHA ${TAG_SHA})"
cd "$WORKDIR"
if [[ -n "${ADBLOCK_RUST_XCFRAMEWORK_PATH:-}" ]]; then
  echo "ERROR: ADBLOCK_RUST_XCFRAMEWORK_PATH is set; unset it for release verification" >&2
  exit 1
fi
swift package resolve
RESOLVED_SHA="$(swift package show-dependencies --format json 2>/dev/null | \
  python3 -c 'import json,sys; d=json.load(sys.stdin); print([p for p in _walk(d) if "adblock-rust" in p.get("url","")][0]["version"])' 2>/dev/null || true)"

swift build
swift test

echo ""
echo "OK: ${VERSION} resolved and built cleanly as a remote consumer."
[[ -n "$RESOLVED_SHA" ]] && echo "Resolved dependency version: $RESOLVED_SHA"
echo "(Expected tag SHA: ${TAG_SHA})"
