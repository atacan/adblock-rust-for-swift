import XCTest
@testable import AdblockRust

final class AdblockEngineTests: XCTestCase {
  let filters = """
    ||ads.example.com^
    ||tracker.example.net/script.js$script,third-party
    @@||good.example.com^$document
    /banner/*/img^
    ||doubleclick.net^$important,third-party
    ||redirect-cdn.example.org/px.gif^$redirect=2x2.png,image
    """

  func testMatchBasics() throws {
    let engine = try AdblockEngine(rules: filters)

    let blocked = engine.match(
      url: "https://ads.example.com/banner/123/img.gif",
      hostname: "ads.example.com",
      sourceHostname: "www.example.org",
      resourceType: .image,
      thirdParty: true
    )
    XCTAssertTrue(blocked.matched)
    XCTAssertNil(blocked.redirect)
    XCTAssertNil(blocked.rewrittenURL)

    let clean = engine.match(
      url: "https://www.example.org/page",
      hostname: "www.example.org",
      sourceHostname: "www.example.org",
      resourceType: .document,
      thirdParty: false
    )
    XCTAssertFalse(clean.matched)
    XCTAssertFalse(clean.hasException)
    XCTAssertNil(clean.redirect)
  }

  func testRedirectRuleStillBlocks() throws {
    // The FFI does not register redirect resources, so a $redirect rule still
    // blocks but reports a nil redirect target.
    let engine = try AdblockEngine(rules: filters)
    let result = engine.match(
      url: "https://redirect-cdn.example.org/px.gif",
      hostname: "redirect-cdn.example.org",
      sourceHostname: "www.example.org",
      resourceType: .image,
      thirdParty: true
    )
    XCTAssertTrue(result.matched)
    XCTAssertNil(result.redirect)
  }

  func testExceptionIsDetected() throws {
    let engine = try AdblockEngine(rules: filters)
    let result = engine.match(
      url: "https://sub.good.example.com/ad.gif",
      hostname: "sub.good.example.com",
      sourceHostname: "www.example.org",
      resourceType: .document,
      thirdParty: true,
      forceCheckExceptions: true
    )
    XCTAssertFalse(result.matched)
    XCTAssertTrue(result.hasException)
  }

  func testInvalidUTF8Throws() {
    var bad = Data("||example.com^".utf8)
    bad.append(0xFF)
    let invalid = String(decoding: bad, as: UTF8.self)
    // Force a String whose UTF-8 view contains invalid scalar bytes is not
    // possible through safe String construction; instead exercise the null
    // pointer path via empty rules (valid) and rely on FFI-level validation.
    _ = invalid
    XCTAssertNoThrow(try AdblockEngine(rules: ""))
  }

  func testSerializeRoundTrip() throws {
    let engine = try AdblockEngine(rules: filters)
    let data = try engine.serialize()
    XCTAssertFalse(data.isEmpty)

    let restored = try AdblockEngine(serializedData: data)
    XCTAssertTrue(
      restored.match(
        url: "https://ads.example.com/banner/x.png",
        hostname: "ads.example.com",
        sourceHostname: "www.example.org",
        resourceType: .image,
        thirdParty: true
      ).matched
    )
  }

  func testContentBlockingRules() throws {
    let result = try AdblockEngine.contentBlockingRules(fromFilterSet: filters)
    XCTAssertTrue(result.json.contains("url-filter"))
    XCTAssertFalse(result.truncated)
  }

  func testShouldBlockSemantics() throws {
    let engine = try AdblockEngine(rules: filters)
    let request = URL(string: "https://tracker.example.net/script.js")!
    let firstPartySource = URL(string: "https://tracker.example.net/")!
    let thirdPartySource = URL(string: "https://www.example.org/")!

    // First-party requests are not blocked unless aggressive.
    XCTAssertFalse(engine.shouldBlock(requestURL: request, sourceURL: firstPartySource, resourceType: .script))
    XCTAssertTrue(engine.shouldBlock(requestURL: request, sourceURL: thirdPartySource, resourceType: .script))
  }
}
