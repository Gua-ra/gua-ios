//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// The GIF service a homeserver describes in its well-known file. Anything outside the contract means there is none.
nonisolated struct GifService: Hashable, Sendable {
    static let wellKnownKey = "global.gua.gif_service"
    static let version: Int64 = 1
    static let maxNameLength = 40
    static let maxAttributionLength = 80
    static let maxMediaHosts = 4
    
    let info: GifProviderInfo
    /// Ends in a slash.
    let baseURL: URL
    
    init?(wellKnown data: Data, language: String, allowsLocalHTTP: Bool = GifHost.allowsLocalHTTP) {
        guard let fields = JSONValue(jsonString: String(data: data, encoding: .utf8))?.objectValue?[Self.wellKnownKey]?.objectValue,
              fields["v"]?.intValue == Self.version,
              let id = fields["id"]?.stringValue, id.wholeMatch(of: /[a-z0-9][a-z0-9._-]{0,31}/) != nil,
              id != KlipyGifProvider.providerID, // Reserved for the client built into the app.
              let name = Self.text(fields["name"], maxLength: Self.maxNameLength),
              let (baseURL, baseHost) = Self.baseURL(fields["base_url"], allowsLocalHTTP: allowsLocalHTTP),
              let mediaHosts = Self.mediaHosts(fields["media_hosts"]) else {
            return nil
        }
        
        var searchPlaceholder: String?
        if let field = Self.optional(fields["search_placeholder"]) {
            guard let placeholders = Self.placeholders(field) else { return nil }
            searchPlaceholder = Self.placeholder(in: placeholders, language: language)
        }
        
        var attribution: GifProviderInfo.Attribution?
        if let field = Self.optional(fields["attribution"]) {
            guard let value = Self.attribution(field) else { return nil }
            attribution = value
        }
        
        info = GifProviderInfo(id: id,
                               name: name,
                               searchPlaceholder: searchPlaceholder,
                               attribution: attribution,
                               allowedHosts: [baseHost] + mediaHosts)
        self.baseURL = baseURL
    }
    
    private static func optional(_ field: JSONValue?) -> JSONValue? {
        field == .null ? nil : field
    }
    
    private static func text(_ field: JSONValue?, maxLength: Int = .max) -> String? {
        guard let text = field?.stringValue, text.unicodeScalars.count <= maxLength,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }
    
    private static func baseURL(_ field: JSONValue?, allowsLocalHTTP: Bool) -> (url: URL, host: GifHost)? {
        guard let string = field?.stringValue,
              var components = URLComponents(string: string, encodingInvalidCharacters: false),
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              let host = components.encodedHost, let allowedHost = GifHost(host + (components.port.map { ":\($0)" } ?? "")) else {
            return nil
        }
        if !components.percentEncodedPath.hasSuffix("/") {
            components.percentEncodedPath += "/"
        }
        guard let url = components.url, GifHost.isSchemeAllowed(of: url, allowsLocalHTTP: allowsLocalHTTP) else { return nil }
        return (url, allowedHost)
    }
    
    private static func mediaHosts(_ field: JSONValue?) -> [GifHost]? {
        guard let values = field?.arrayValue, (1...maxMediaHosts).contains(values.count) else { return nil }
        let hosts = values.compactMap { $0.stringValue.flatMap(GifHost.init) }
        return hosts.count == values.count ? hosts : nil
    }
    
    /// Without the blank ones, so that the next best is picked.
    private static func placeholders(_ field: JSONValue) -> [String: String]? {
        guard let fields = field.objectValue else { return nil }
        let placeholders = fields.compactMapValues(\.stringValue)
        return placeholders.count == fields.count ? placeholders.filter { text(.string($0.value)) != nil } : nil
    }
    
    /// The exact tag, then the language alone.
    private static func placeholder(in placeholders: [String: String], language: String) -> String? {
        let placeholders = Dictionary(placeholders.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
        let tag = language.lowercased()
        return placeholders[tag] ?? placeholders[String(tag.prefix { $0 != "-" })]
    }
    
    private static func attribution(_ field: JSONValue) -> GifProviderInfo.Attribution? {
        guard let fields = field.objectValue, let text = text(fields["text"], maxLength: maxAttributionLength) else { return nil }
        guard let urlField = optional(fields["url"]) else { return .init(text: text, url: nil) }
        guard let string = urlField.stringValue, let url = URL(string: string, encodingInvalidCharacters: false), url.host()?.isEmpty == false,
              GifHost.isSchemeAllowed(of: url, allowsLocalHTTP: false) else {
            return nil
        }
        return .init(text: text, url: url)
    }
}
