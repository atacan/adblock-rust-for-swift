// SPDX-License-Identifier: Apache-2.0
import Foundation
import AdblockRust

// Deterministic synthetic filter list approximating the shape of real
// EasyList-style input (~9.5k rules across common rule kinds). Generated
// offline; no network access is required or performed.
enum LargeFilterSet {
  static let domainLabels = [
    "ads", "tracker", "metrics", "analytics", "banner", "promo", "telemetry",
    "cdn", "static", "media", "img", "js", "partner", "affiliate",
    "www", "mobile", "api", "content",
  ]
  static let tlDs = ["com", "net", "org", "io", "co"]
  static let paths = [
    "/ads/banner.js", "/tracker.min.js", "/pixel.gif", "/analytics/collect",
    "/promos/300x250.png", "/iframe/ad.html", "/video/preroll.mp4",
    "/css/overlay.css", "/fonts/tracker.woff2", "/api/beacon",
  ]
  static let options = [
    "", "$script", "$image", "$third-party", "$script,third-party",
    "$subdocument,third-party", "$important,third-party", "$media", "$font",
  ]

  static let text: String = {
    var lines: [String] = []
    lines.reserveCapacity(9_500)
    for i in 0..<9_500 {
      let subdomain = domainLabels[i % domainLabels.count]
      let label = domainLabels[(i * 7 + 3) % domainLabels.count]
      let tld = tlDs[i % tlDs.count]
      switch i % 10 {
      case 0:
        lines.append("||\(subdomain).example\(i % 97).\(label).\(tld)^")
      case 1:
        lines.append("||\(subdomain)\(i % 500).\(tld)/\(paths[i % paths.count])\(options[i % options.count])")
      case 2:
        lines.append("@@||good\(i % 400).example.\(tld)^$document")
      case 3:
        lines.append("/banner\(i % 300)*/img^")
      case 4:
        lines.append("-ad-\(i % 150)x\((i * 3) % 400)-.")
      case 5:
        lines.append("\(label)server\(i % 250).")
      case 6:
        lines.append("||doubleclick\(i % 13).net^$important,third-party")
      case 7:
        lines.append("##.ad-\(label)-\(i % 90)")
      case 8:
        lines.append("example\(i % 77).\(tld)/ads/*")
      default:
        lines.append("||tracking-\(i % 1000).\(tld)^$xmlhttprequest,third-party")
      }
    }
    return lines.joined(separator: "\n")
  }()
}

nonisolated(unsafe) let largeEngine = try! AdblockEngine(rules: LargeFilterSet.text)
nonisolated(unsafe) let largeSerialized: Data = {
  try! AdblockEngine(rules: LargeFilterSet.text).serialize()
}()

let largeRequestURL = URL(string: "https://ads.tracking-42.com/video/preroll.mp4")!
let largeSourceURL = URL(string: "https://www.example.org/article")!
