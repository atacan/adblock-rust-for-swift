// SPDX-License-Identifier: Apache-2.0
import CAdblockRust
import Foundation

public enum AdblockRustError: Error, LocalizedError {
  case invalidUTF8
  case engineCreationFailed(String)
  case contentBlockerConversionFailed(String)
  case serializationFailed

  public var errorDescription: String? {
    switch self {
    case .invalidUTF8:
      return "Input was not valid UTF-8."
    case .engineCreationFailed(let message):
      return message
    case .contentBlockerConversionFailed(let message):
      return message
    case .serializationFailed:
      return "The engine did not return serialized data."
    }
  }
}

public final class AdblockEngine {
  public enum ResourceType: String {
    case document
    case subdocument
    case script
    case image
    case stylesheet
    case xmlhttprequest
    case media
    case font
    case other

    fileprivate var ffiValue: AbrResourceType {
      switch self {
      case .document: return AbrResourceTypeDocument
      case .subdocument: return AbrResourceTypeSubdocument
      case .script: return AbrResourceTypeScript
      case .image: return AbrResourceTypeImage
      case .stylesheet: return AbrResourceTypeStylesheet
      case .xmlhttprequest: return AbrResourceTypeXmlHttpRequest
      case .media: return AbrResourceTypeMedia
      case .font: return AbrResourceTypeFont
      case .other: return AbrResourceTypeOther
      }
    }
  }

  public struct MatchResult: Sendable {
    public let matched: Bool
    public let important: Bool
    public let hasException: Bool
    public let redirect: String?
    public let rewrittenURL: String?
  }

  public struct ContentBlockingRules: Sendable {
    public let json: String
    public let truncated: Bool
  }

  private let raw: OpaquePointer

  public init() {
    raw = abr_engine_new()
  }

  public init(rules: String) throws {
    var error: UnsafeMutablePointer<CChar>?
    var rules = rules
    let engine = rules.withUTF8 { buffer in
      abr_engine_from_rules(
        buffer.baseAddress,
        buffer.count,
        &error
      )
    }
    guard let engine else {
      let message = Self.takeString(error) ?? "Failed to create adblock engine."
      throw AdblockRustError.engineCreationFailed(message)
    }
    raw = engine
  }

  public init(serializedData: Data) throws {
    var error: UnsafeMutablePointer<CChar>?
    let engine = serializedData.withUnsafeBytes { bytes in
      abr_engine_from_serialized(
        bytes.bindMemory(to: UInt8.self).baseAddress,
        bytes.count,
        &error
      )
    }
    guard let engine else {
      let message = Self.takeString(error) ?? "Failed to deserialize adblock engine."
      throw AdblockRustError.engineCreationFailed(message)
    }
    raw = engine
  }

  deinit {
    abr_engine_destroy(raw)
  }

  public func match(
    url: String,
    hostname: String,
    sourceHostname: String,
    resourceType: ResourceType,
    thirdParty: Bool,
    previouslyMatchedRule: Bool = false,
    forceCheckExceptions: Bool = false
  ) -> MatchResult {
    let result = url.withCString { urlPointer in
      hostname.withCString { hostnamePointer in
        sourceHostname.withCString { sourcePointer in
          abr_engine_matches(
            raw,
            urlPointer,
            hostnamePointer,
            sourcePointer,
            resourceType.ffiValue,
            thirdParty,
            previouslyMatchedRule,
            forceCheckExceptions
          )
        }
      }
    }

    defer { abr_match_result_destroy(result) }
    return MatchResult(
      matched: result.matched,
      important: result.important,
      hasException: result.has_exception,
      redirect: Self.string(result.redirect),
      rewrittenURL: Self.string(result.rewritten_url)
    )
  }

  public func shouldBlock(
    requestURL: URL,
    sourceURL: URL,
    resourceType: ResourceType,
    aggressive: Bool = false
  ) -> Bool {
    guard requestURL.scheme != "data",
      let requestHost = requestURL.host,
      let sourceHost = sourceURL.host
    else {
      return false
    }

    let thirdParty = requestHost != sourceHost
    if !aggressive && !thirdParty {
      return false
    }

    return match(
      url: requestURL.absoluteString,
      hostname: requestHost,
      sourceHostname: sourceHost,
      resourceType: resourceType,
      thirdParty: thirdParty
    ).matched
  }

  public func serialize() throws -> Data {
    let buffer = abr_engine_serialize(raw)
    defer { abr_free_byte_buffer(buffer) }
    guard let data = buffer.data, buffer.len > 0 else {
      throw AdblockRustError.serializationFailed
    }
    return Data(bytes: data, count: buffer.len)
  }

  /// Converts network rules to a single WebKit rule list.
  ///
  /// Rules over WebKit's limit of 150,000 are dropped and `truncated` is set. Use
  /// ``contentBlockingRuleLists(fromFilterSet:includesCosmeticRules:maximumRulesPerList:)`` to
  /// keep them all.
  public static func contentBlockingRules(fromFilterSet rules: String) throws
    -> ContentBlockingRules
  {
    var rules = rules
    let result = rules.withUTF8 { buffer in
      abr_content_blocking_rules_from_filter_set(
        buffer.baseAddress,
        buffer.count
      )
    }
    defer { abr_content_blocking_rules_result_destroy(result) }

    guard result.ok else {
      let message = Self.string(result.error_message)
        ?? "Failed to convert rules to content-blocking JSON."
      throw AdblockRustError.contentBlockerConversionFailed(message)
    }
    return ContentBlockingRules(
      json: Self.string(result.rules_json) ?? "[]",
      truncated: result.truncated
    )
  }

  /// Converts a filter set to as many WebKit rule lists as it needs. Compile each one under its
  /// own identifier and add them all to the same `WKUserContentController`.
  ///
  /// Exceptions only apply to the filter set they are passed with, so join all filter lists into
  /// one `rules` string instead of converting them one by one.
  ///
  /// - Parameters:
  ///   - includesCosmeticRules: Also hide page elements, for `##` rules that WebKit can express.
  ///     Scriptlets, procedural filters and `:style()` rules are skipped.
  ///   - maximumRulesPerList: WebKit's limit is 150,000, but 50,000 on older systems.
  /// - Returns: The JSON of each list. Empty if the filter set blocks and hides nothing.
  public static func contentBlockingRuleLists(
    fromFilterSet rules: String,
    includesCosmeticRules: Bool = false,
    maximumRulesPerList: Int = 150_000
  ) throws -> [String] {
    var rules = rules
    let result = rules.withUTF8 { buffer in
      abr_content_blocking_rule_lists_from_filter_set(
        buffer.baseAddress,
        buffer.count,
        includesCosmeticRules,
        max(0, maximumRulesPerList)
      )
    }
    defer { abr_content_blocking_rule_lists_result_destroy(result) }

    guard result.ok else {
      let message = Self.string(result.error_message)
        ?? "Failed to convert rules to content-blocking JSON."
      throw AdblockRustError.contentBlockerConversionFailed(message)
    }
    return UnsafeBufferPointer(start: result.rule_lists, count: result.rule_lists_len)
      .compactMap { Self.string($0) }
  }

  private static func string(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    let value = String(cString: pointer)
    return value.isEmpty ? nil : value
  }

  private static func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
    defer { abr_free_string(pointer) }
    return string(pointer)
  }
}
