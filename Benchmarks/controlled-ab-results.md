# Controlled A/B benchmark results (PR #2)

## Methodology

- Baseline commit: `72d699e5125584c0d8dfdf35393eeb2609122d1c` (`benchmarks` branch, pre-optimization)
- Optimized commit: `6069d65a43636c69cae00da72f7bdee58adeaa7f` (PR #2 head)
- Both sides built **locally** with the identical Rust toolchain and the same
  host-only XCFramework build procedure (artifact/toolchain equivalence).
- 8 alternating before/after rounds; **medians** reported.
- Harness: [ordo-one/package-benchmark](https://github.com/ordo-one/package-benchmark) 1.36.0,
  wall-clock + malloc-count metrics.

## Environment

- Host: MacBookPro.box — Apple M1 Max (arm64, 10 cores), 16 GB RAM
- Kernel: Darwin 25.6.0 (xnu-12377.161.14~5/RELEASE_ARM64_T6000)
- Toolchain: Swift as pinned in repo at time of run; Rust via `rust-toolchain.toml`

## Headline medians (from PR #2)

| Benchmark | Before (median) | After (median) | Wall-clock delta | Allocation delta |
|---|---:|---:|---:|---:|
| match hot path | 1208 ns | 1042 ns | −14% | 10 → 8 (deterministic) |
| shouldBlock | 1687 ns | 1708 ns | ≈ neutral (within noise) | 12 → 10 (deterministic) |
| engine init from filter set | — | — | within noise | 1370 → 1360 (deterministic) |

Allocation reductions reproduced exactly in every round. The wall-clock win is
concentrated in `match`; `shouldBlock` cost is dominated by Foundation URL work.

## Supplementary p50 values from stored package-benchmark baselines

The raw per-round samples of the 8 alternating rounds were not retained; only the
medians above (reported in PR #2) and the harness baseline files under
`Benchmarks/.benchmarkBaselines/` remain. The baselines store HDR histograms; the
p50s below are derived from them and are consistent with (but not a substitute for)
the controlled-round medians.

| Benchmark | Baseline | Wall-clock p50 | mallocs p50 |
|---|---|---:|---:|
| match hot path | before | 1168 ns | 11 |
| match hot path | optimized | 751 ns | 9 |
| large: match hot path | optimized | 876 ns | 8 |
| shouldBlock | before | 1668 ns | 13 |
| shouldBlock | optimized | 1209 ns | 11 |
| engine init from filter set | before | 8656 µs | 1371 |
| engine init from filter set | optimized | 8306 µs | 1361 |
| serialize engine | before | 7015 µs | 438 |
| serialize engine | optimized | 6565 µs | 437 |
| deserialize engine | before | 11545 µs | 3134 |
| deserialize engine | optimized | 11202 µs | 3133 |

Note: the isolated-experiment numbers quoted in the PR description for the enum
change alone (match 1167 → 750–791 ns) are visible in these single-run baseline
p50s; the controlled alternating-round medians (−14%) are the defensible headline.
