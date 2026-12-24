//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Names the field that broke the format, never what it held, so it can be logged.
nonisolated struct ServiceCardFormatError: Error, Equatable {
    let field: String
}

/// Reads a JSON object from a service. A field of another type than asked for throws, a null one reads as missing.
nonisolated struct ServiceCardObject {
    /// Decoding is recursive and timeline items are built on small stacks, so deeper JSON is refused before it is decoded.
    private static let maxDepth = 32
    
    private let fields: [String: JSONValue]
    
    init(_ value: JSONValue, field: String) throws {
        guard case .object(let fields) = value else {
            throw ServiceCardFormatError(field: field)
        }
        self.fields = fields
    }
    
    init(data: Data) throws {
        guard Self.isShallow(data), let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw ServiceCardFormatError(field: "answer")
        }
        try self.init(value, field: "answer")
    }
    
    static func isShallow(_ json: some Sequence<UInt8>) -> Bool {
        var depth = 0
        var isInString = false
        var isEscaped = false
        for byte in json {
            if isInString {
                switch byte {
                case _ where isEscaped: isEscaped = false
                case UInt8(ascii: "\\"): isEscaped = true
                case UInt8(ascii: "\""): isInString = false
                default: break
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""):
                isInString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                guard depth <= maxDepth else { return false }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
            default:
                break
            }
        }
        return true
    }
    
    /// Text to show, with the content rules applied and no line break inside an amount. Blank text reads as missing.
    func optionalText(_ key: String, max: Int = ServiceCardText.MaxLength.other) throws -> String? {
        guard let text = try string(key), !text.trimmingGuaWhiteSpace().isEmpty else {
            return nil
        }
        guard text.unicodeScalars.count <= max, ServiceCardText.isAllowed(text) else {
            throw ServiceCardFormatError(field: key)
        }
        return text.keepingAmountsTogether
    }
    
    func text(_ key: String, max: Int = ServiceCardText.MaxLength.other) throws -> String {
        try required(optionalText(key, max: max), key)
    }
    
    /// A string without the content rules, which the caller has to check.
    func string(_ key: String) throws -> String? {
        try value(key) { $0.stringValue }
    }
    
    func integer(_ key: String) throws -> Int64? {
        try value(key) { $0.intValue }
    }
    
    func bool(_ key: String) throws -> Bool? {
        try value(key) { $0.boolValue }
    }
    
    func object(_ key: String) throws -> ServiceCardObject? {
        guard let value = field(key) else { return nil }
        return try ServiceCardObject(value, field: key)
    }
    
    /// A missing list reads as empty.
    func objects(_ key: String) throws -> [ServiceCardObject] {
        try (value(key) { $0.arrayValue } ?? []).map { try ServiceCardObject($0, field: key) }
    }
    
    func strings(_ key: String) throws -> [String] {
        try (value(key) { $0.arrayValue } ?? []).map { try required($0.stringValue, key) }
    }
    
    func required<Value>(_ value: Value?, _ key: String) throws -> Value {
        guard let value else {
            throw ServiceCardFormatError(field: key)
        }
        return value
    }
    
    private func field(_ key: String) -> JSONValue? {
        fields[key] == .null ? nil : fields[key]
    }
    
    private func value<Value>(_ key: String, as cast: (JSONValue) -> Value?) throws -> Value? {
        guard let field = field(key) else { return nil }
        return try required(cast(field), key)
    }
}
