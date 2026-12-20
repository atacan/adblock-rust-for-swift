#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Writes NOTICE: the Rust crates built into AdblockRustFFI.xcframework, from
# the FFI crate's Cargo.lock, with their licences. The ones under the Mozilla
# Public License 2.0 are named first, with where their source is: they are
# built unmodified, and the MPL asks that a binary say where its covered
# source can be had. Run it after Cargo.lock changes.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root/Native/adblock-rust-ffi"
cargo metadata --locked --format-version 1 | python3 -I -c '
import json, sys

metadata = json.load(sys.stdin)
resolve = metadata["resolve"]
nodes = {node["id"]: node for node in resolve["nodes"]}
packages = {package["id"]: package for package in metadata["packages"]}
root = resolve["root"]

# The crates the library is built from: its normal dependencies, all the way down.
seen, stack = set(), [root]
while stack:
    current = stack.pop()
    if current in seen:
        continue
    seen.add(current)
    for dependency in nodes[current]["deps"]:
        if any(kind["kind"] is None for kind in dependency["dep_kinds"]):
            stack.append(dependency["pkg"])
crates = sorted((packages[i] for i in seen if i != root), key=lambda p: (p["name"], p["version"]))

def source(package):
    if package.get("repository"):
        return package["repository"]
    return "https://crates.io/crates/" + package["name"]

def where(package):
    origin = package.get("source") or ""
    if origin.startswith("git+"):
        url, _, commit = origin[4:].partition("#")
        return url.split("?")[0] + " at commit " + commit
    return "https://crates.io/crates/{0}/{1} (source: {2})".format(package["name"], package["version"], source(package))

mpl = [p for p in crates if "MPL" in (p.get("license") or "")]
lines = [
    "AdblockRust",
    "",
    "The Swift code, the C header and the FFI crate in this repository are",
    "licensed under the Apache License, Version 2.0 (see LICENSE).",
    "",
    "AdblockRustFFI.xcframework is built from the FFI crate and the Rust crates",
    "below, which are linked into it unmodified, each under its own licence.",
    "",
    "Under the Mozilla Public License, Version 2.0",
    "(https://mozilla.org/MPL/2.0/). Their source, unmodified, is at:",
    "",
]
for package in mpl:
    lines.append("  {0} {1}: {2}".format(package["name"], package["version"], where(package)))
lines += ["", "The others:", ""]
for package in crates:
    if package in mpl:
        continue
    lines.append("  {0} {1}, {2}: {3}".format(package["name"], package["version"], package.get("license") or "see its source", source(package)))
print("\n".join(lines))
' >"$root/NOTICE"
echo "wrote $root/NOTICE"
