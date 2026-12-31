// SPDX-License-Identifier: Apache-2.0
import WebKit
import XCTest
@testable import AdblockRust

final class ContentBlockingRuleListTests: XCTestCase {
  func testCosmeticRulesAreOptIn() throws {
    let rules = "||ads.example.com^\n##.ad"
    let networkOnly = try AdblockEngine.contentBlockingRuleLists(fromFilterSet: rules)
    XCTAssertEqual(networkOnly.count, 1)
    XCTAssertFalse(networkOnly[0].contains("css-display-none"))

    let all = try AdblockEngine.contentBlockingRuleLists(
      fromFilterSet: rules, includesCosmeticRules: true)
    XCTAssertEqual(all.count, 2)
    XCTAssertTrue(all[1].contains("css-display-none"))
  }

  func testLargeFilterSetIsSplit() throws {
    let rules = (0..<5).map { "||ad\($0).example^" }.joined(separator: "\n")
    // Each list also holds the converter's own first-party document exception.
    let lists = try AdblockEngine.contentBlockingRuleLists(
      fromFilterSet: rules, maximumRulesPerList: 3)
    XCTAssertEqual(lists.count, 3)
    for index in 0..<5 {
      XCTAssertEqual(lists.filter { $0.contains("ad\(index)\\\\.example") }.count, 1)
    }
  }

  func testEmptyFilterSetHasNoLists() throws {
    XCTAssertEqual(
      try AdblockEngine.contentBlockingRuleLists(fromFilterSet: "", includesCosmeticRules: true), [])
  }

  func testLimitWithoutRoomForRulesThrows() {
    for limit in [-1, 0, 1] {
      XCTAssertThrowsError(
        try AdblockEngine.contentBlockingRuleLists(
          fromFilterSet: "||ads.example.com^", maximumRulesPerList: limit))
    }
  }

  /// Checks what WebKit does with the converted cosmetic rules, not just their JSON.
  @MainActor
  func testCosmeticRulesInWebKit() async throws {
    let rules = """
      ##.ad
      plain.example,other.example##.own
      excepted.example#@#.ad
      excepted.example#@#.content
      @@||plain.example^$generichide
      """
    let configuration = WKWebViewConfiguration()
    configuration.setURLSchemeHandler(PageHandler(), forURLScheme: "test")
    let lists = try AdblockEngine.contentBlockingRuleLists(
      fromFilterSet: rules, includesCosmeticRules: true)
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("AdblockRustTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try XCTUnwrap(WKContentRuleListStore(url: directory))
    for (index, json) in lists.enumerated() {
      let list = try await store.compileContentRuleList(
        forIdentifier: "test-\(index)", encodedContentRuleList: json)
      configuration.userContentController.add(try XCTUnwrap(list))
    }
    let webView = WKWebView(frame: .zero, configuration: configuration)

    let hidden = { (host: String) in try await self.hiddenClasses(on: host, in: webView) }
    let ordinary = try await hidden("ordinary.example")
    XCTAssertEqual(ordinary, "ad")
    let other = try await hidden("other.example")
    XCTAssertEqual(other, "ad own")
    let excepted = try await hidden("excepted.example")
    XCTAssertEqual(excepted, "")
    let genericHide = try await hidden("plain.example")
    XCTAssertEqual(genericHide, "own")
  }

  @MainActor
  private func hiddenClasses(on host: String, in webView: WKWebView) async throws -> String {
    let loaded = expectation(description: "loaded \(host)")
    let delegate = LoadDelegate { loaded.fulfill() }
    webView.navigationDelegate = delegate
    webView.load(URLRequest(url: URL(string: "test://\(host)/")!))
    await fulfillment(of: [loaded], timeout: 20)
    let result = try await webView.evaluateJavaScript(
      """
      [...document.querySelectorAll('div')]
        .filter(e => getComputedStyle(e).display === 'none').map(e => e.className).join(' ')
      """)
    return try XCTUnwrap(result as? String)
  }
}

private final class LoadDelegate: NSObject, WKNavigationDelegate {
  private let onFinish: () -> Void

  init(onFinish: @escaping () -> Void) {
    self.onFinish = onFinish
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    onFinish()
  }
}

private final class PageHandler: NSObject, WKURLSchemeHandler {
  func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
    let html = "<div class=ad>1</div><div class=own>2</div><div class=content>3</div>"
    let url = task.request.url!
    task.didReceive(
      URLResponse(
        url: url, mimeType: "text/html", expectedContentLength: html.utf8.count,
        textEncodingName: "utf-8"))
    task.didReceive(Data(html.utf8))
    task.didFinish()
  }

  func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
