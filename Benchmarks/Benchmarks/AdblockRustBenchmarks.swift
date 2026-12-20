// SPDX-License-Identifier: Apache-2.0
import Benchmark
import Foundation
import AdblockRust

let sampleFilters = """
||ads.example.com^
||tracker.example.net/script.js$script,third-party
@@||good.example.com^$document
/banner/*/img^
/example.com/$image,media,script
-ad-300x250.
adserver.
||doubleclick.net^$important
"""

func makeEngine() throws -> AdblockEngine {
  try AdblockEngine(rules: sampleFilters)
}

let benchmarks: @Sendable () -> Void = {
  let defaultMetrics: [BenchmarkMetric] = [.wallClock, .mallocCountTotal]

  Benchmark("engine init from filter set", configuration: .init(metrics: defaultMetrics)) { _ in
    for _ in 0..<10 {
      blackHole(try makeEngine())
    }
  }

  Benchmark("match hot path", configuration: .init(metrics: defaultMetrics)) { benchmark in
    let engine = try! makeEngine()
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
      blackHole(
        engine.match(
          url: "https://ads.example.com/banner/123/img.gif",
          hostname: "ads.example.com",
          sourceHostname: "www.example.org",
          resourceType: .image,
          thirdParty: true
        )
      )
    }
    benchmark.stopMeasurement()
  }

  Benchmark("shouldBlock", configuration: .init(metrics: defaultMetrics)) { benchmark in
    let engine = try! makeEngine()
    let requestURL = URL(string: "https://tracker.example.net/script.js")!
    let sourceURL = URL(string: "https://www.example.org/")!
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
      blackHole(
        engine.shouldBlock(requestURL: requestURL, sourceURL: sourceURL, resourceType: .script)
      )
    }
    benchmark.stopMeasurement()
  }

  Benchmark("serialize engine", configuration: .init(metrics: defaultMetrics)) { _ in
    let engine = try! makeEngine()
    for _ in 0..<100 {
      blackHole(try engine.serialize())
    }
  }

  Benchmark("deserialize engine", configuration: .init(metrics: defaultMetrics)) { _ in
    let engine = try! makeEngine()
    let data = try! engine.serialize()
    for _ in 0..<100 {
      blackHole(try AdblockEngine(serializedData: data))
    }
  }

  Benchmark("content blocking rules conversion", configuration: .init(metrics: defaultMetrics)) { _ in
    for _ in 0..<100 {
      blackHole(try AdblockEngine.contentBlockingRules(fromFilterSet: sampleFilters))
    }
  }

  // Realistic-scale workload (deterministic ~9.5k-rule synthetic filter list)

  Benchmark(
    "large: engine init from filter set",
    configuration: .init(metrics: defaultMetrics)
  ) { _ in
    blackHole(try AdblockEngine(rules: LargeFilterSet.text))
  }

  Benchmark(
    "large: match miss",
    configuration: .init(metrics: defaultMetrics)
  ) { benchmark in
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
      blackHole(
        largeEngine.match(
          url: "https://ads.tracking-42.com/video/preroll.mp4",
          hostname: "ads.tracking-42.com",
          sourceHostname: "www.example.org",
          resourceType: .media,
          thirdParty: true
        )
      )
    }
    benchmark.stopMeasurement()
  }

  // The fixture generates ||tracking-49.co^$xmlhttprequest,third-party
  // (i = 49), so this request deterministically matches a network rule.
  Benchmark(
    "large: match hit",
    configuration: .init(metrics: defaultMetrics)
  ) { benchmark in
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
      blackHole(
        largeEngine.match(
          url: "https://tracking-49.co/ads/banner.js",
          hostname: "tracking-49.co",
          sourceHostname: "www.example.org",
          resourceType: .xmlhttprequest,
          thirdParty: true
        )
      )
    }
    benchmark.stopMeasurement()
  }

  Benchmark(
    "large: shouldBlock",
    configuration: .init(metrics: defaultMetrics)
  ) { benchmark in
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
      blackHole(
        largeEngine.shouldBlock(
          requestURL: largeRequestURL,
          sourceURL: largeSourceURL,
          resourceType: .media
        )
      )
    }
    benchmark.stopMeasurement()
  }

  Benchmark(
    "large: serialize engine",
    configuration: .init(metrics: defaultMetrics)
  ) { _ in
    blackHole(try largeEngine.serialize())
  }

  Benchmark(
    "large: deserialize engine",
    configuration: .init(metrics: defaultMetrics)
  ) { _ in
    blackHole(try AdblockEngine(serializedData: largeSerialized))
  }

  Benchmark(
    "large: content blocking rules conversion",
    configuration: .init(metrics: defaultMetrics)
  ) { _ in
    blackHole(try AdblockEngine.contentBlockingRules(fromFilterSet: LargeFilterSet.text))
  }
}
