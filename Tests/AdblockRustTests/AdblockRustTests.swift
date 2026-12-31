// SPDX-License-Identifier: Apache-2.0
import XCTest
import CAdblockRust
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

  func testInvalidUTF8RejectedAtFFILevel() {
    // Swift String cannot hold invalid UTF-8, so exercise the FFI directly
    // with bytes that are not valid UTF-8.
    var error: UnsafeMutablePointer<CChar>?
    var bytes = Array("||example.com^".utf8)
    bytes.append(0xFF)
    let engine = bytes.withUnsafeBufferPointer { buffer in
      abr_engine_from_rules(buffer.baseAddress, buffer.count, &error)
    }
    XCTAssertNil(engine)
    XCTAssertNotNil(error)
    abr_free_string(error)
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

  private func match(
    _ rules: String,
    host: String,
    resourceType: AdblockEngine.ResourceType = .script,
    previouslyMatchedRule: Bool = false
  ) throws -> AdblockEngine.MatchResult {
    try AdblockEngine(rules: rules).match(
      url: "https://\(host)/a.js",
      hostname: host,
      sourceHostname: "www.example.org",
      resourceType: resourceType,
      thirdParty: true,
      previouslyMatchedRule: previouslyMatchedRule
    )
  }

  func testExceptionOverridesBlockUnlessImportant() throws {
    let normal = try match("||x.example.com^\n@@||x.example.com^", host: "x.example.com")
    XCTAssertFalse(normal.matched)
    XCTAssertTrue(normal.hasException)

    let important = try match(
      "||x.example.com^$important\n@@||x.example.com^", host: "x.example.com")
    XCTAssertTrue(important.matched)
    XCTAssertTrue(important.important)
    XCTAssertFalse(important.hasException)
  }

  func testPreviouslyMatchedRuleBlocksUnlessExcepted() throws {
    let noRule = try match(
      "||other.example.com^", host: "x.example.com", previouslyMatchedRule: true)
    XCTAssertTrue(noRule.matched)

    let excepted = try match(
      "@@||x.example.com^", host: "x.example.com", previouslyMatchedRule: true)
    XCTAssertFalse(excepted.matched)
    XCTAssertTrue(excepted.hasException)
  }

  func testRulesNeedingUnexposedRequestInfoDoNotMatch() throws {
    // The FFI passes no HTTP method and has no popup resource type, so these
    // rules must stay inert instead of blocking every request to the host.
    XCTAssertFalse(try match("||x.example.com^$method=post", host: "x.example.com").matched)
    XCTAssertFalse(
      try match("||x.example.com^$popup", host: "x.example.com", resourceType: .document).matched)
  }

  func testSerializedDataFromAnotherFormatVersionIsRejected() throws {
    var data = try AdblockEngine(rules: filters).serialize()
    // Byte 4, after the 4-byte magic, is the format version.
    data[4] -= 1
    XCTAssertThrowsError(try AdblockEngine(serializedData: data))
  }
}
