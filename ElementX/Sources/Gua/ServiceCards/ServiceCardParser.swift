//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation
import LRUCache
import SwiftSoup

nonisolated enum ServiceCardParser {
    static let contentKey = "global.gua.card"
    
    private static let maxCardBytes = 8192
    private static let maxRefLength = 64
    private static let fillerTags: Set = ["body", "p", "div", "span", "br", "a"]
    /// Also caches rejected cards because every timeline diff rebuilds all items.
    private static let cache = LRUCache<SHA256.Digest, ServiceCard?>(countLimit: 200)
    
    private struct Event: Decodable {
        let content: Content
    }
    
    private struct Content: Decodable {
        let displayed: Message?
        
        private enum CodingKeys: String, CodingKey {
            case relation = "m.relates_to", newContent = "m.new_content"
        }
        
        private enum RelationCodingKeys: String, CodingKey {
            case type = "rel_type"
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let relation = try? container.nestedContainer(keyedBy: RelationCodingKeys.self, forKey: .relation)
            let isReplacement = (try? relation?.decode(String.self, forKey: .type)) == "m.replace"
            displayed = isReplacement ? try? container.decode(Message.self, forKey: .newContent) : try? Message(from: decoder)
        }
    }
    
    private struct Message: Decodable {
        let messageType: String
        let body: String
        let formattedBody: String?
        let card: JSONValue
        
        private enum CodingKeys: String, CodingKey {
            case messageType = "msgtype", body, format, formattedBody = "formatted_body", card = "global.gua.card"
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            messageType = try container.decode(String.self, forKey: .messageType)
            body = try container.decode(String.self, forKey: .body)
            let format = try? container.decode(String.self, forKey: .format)
            formattedBody = format == "org.matrix.custom.html" ? try? container.decode(String.self, forKey: .formattedBody) : nil
            card = try container.decode(JSONValue.self, forKey: .card)
        }
    }
    
    static func parse(eventJSON: String) -> ServiceCard? {
        guard eventJSON.contains(contentKey) else {
            return nil
        }
        
        let data = Data(eventJSON.utf8)
        let key = SHA256.hash(data: data)
        if let cached = cache.value(forKey: key) {
            return cached
        }
        
        let card = card(eventJSON: eventJSON, data: data)
        cache.setValue(card, forKey: key)
        return card
    }
    
    private static func card(eventJSON: String, data: Data) -> ServiceCard? {
        guard ServiceCardObject.isShallow(data),
              let message = (try? JSONDecoder().decode(Event.self, from: data))?.content.displayed else {
            return nil
        }
        do {
            return try card(in: message, buttons: GuaMessageActionParser.parse(eventJSON: eventJSON))
        } catch {
            MXLog.info("Ignoring a service card: \(error)")
            return nil
        }
    }
    
    private static func card(in message: Message, buttons: GuaMessageActionParser.Result) throws -> ServiceCard {
        let object = try ServiceCardObject(message.card, field: contentKey)
        try check(message.messageType == "m.text", "msgtype")
        try check(message.card.jsonString.utf8.count <= maxCardBytes, "size")
        try check(object.integer("v") == 1, "v")
        
        let service = try object.required(object.string("service"), "service")
        try check(isOrigin(service), "service")
        let ref = try object.string("ref")
        try check(ref.map(isRef) ?? true, "ref")
        
        let content = try ServiceCardContent(object)
        let body = message.body.keepingAmountsTogether
        try check(content.amounts.allSatisfy { body.containsExactly($0) }, "body")
        
        let pay = try object.string("pay")
        try check(pay.map { pay in buttons.actions.contains { $0.rawURL.isIdentical(to: pay) } } ?? true, "pay")
        try check(buttons.actions.allSatisfy { isInside($0.rawURL, service: service) }, GuaMessageActionParser.contentKey)
        try check(linksStayInside(service, message: message), "links")
        
        return try ServiceCard(service: service,
                               ref: ref,
                               replacement: replacement(object.string("replaces"), in: message, hiddenLink: buttons.fallback),
                               eyebrow: object.object("eyebrow").map { try ServiceCard.Eyebrow(icon: $0.icon("icon"), text: $0.text("text")) },
                               content: content,
                               pay: pay)
    }
    
    private static func check(_ condition: Bool, _ field: String) throws {
        guard condition else {
            throw ServiceCardFormatError(field: field)
        }
    }
    
    /// `https://`, host and optional port. `isAllowedURL` rejects user info.
    private static func isOrigin(_ service: String) -> Bool {
        GuaMessageActionParser.isAllowedURL(service) && !service.dropFirst("https://".count).contains { "/?#".contains($0) }
    }
    
    static func isRef(_ ref: String) -> Bool {
        (1...maxRefLength).contains(ref.utf8.count)
            && ref.utf8.allSatisfy { isLetterOrDigit($0) || "._-".utf8.contains($0) }
            && ServiceCardText.isAllowed(ref)
    }
    
    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"): true
        default: false
        }
    }
    
    /// Compares raw strings because URL parsers disagree on host boundaries.
    private static func isInside(_ link: String, service: String) -> Bool {
        guard link.utf8.starts(with: service.utf8) else {
            return false
        }
        return link.utf8.dropFirst(service.utf8.count).first.map { "/?#".utf8.contains($0) } ?? true
    }
    
    private static func isUserMention(_ link: String) -> Bool {
        let prefix = "https://matrix.to/#/"
        let target = link.dropFirst(prefix.count)
        return link.hasPrefix(prefix) && (target.hasPrefix("@") || target.hasPrefix("%40")) && !target.contains("/")
    }
    
    /// Also checks plain URLs in the text of both bodies because clients linkify them.
    private static func linksStayInside(_ service: String, message: Message) throws -> Bool {
        guard addressesStayInside(service, text: message.body) else {
            return false
        }
        guard let formattedBody = message.formattedBody else {
            return true
        }
        guard let document = GuaMessageActionParser.strictDocument(formattedBody) else {
            return false
        }
        return try document.select("a[href]").allSatisfy { try isAllowed($0.attr("href"), service: service) }
            && addressesStayInside(service, text: GuaMessageActionParser.textContent(of: document))
    }
    
    private static func isAllowed(_ link: String, service: String) -> Bool {
        isInside(link, service: service) || isUserMention(link)
    }
    
    /// Text nodes are concatenated without a separator, which can leave other text directly before a scheme. Only the five characters
    /// before each `://` are therefore compared with `https`. URLs are checked one at a time to limit memory use for a word that
    /// contains thousands of them.
    private static func addressesStayInside(_ service: String, text: String) -> Bool {
        let scheme = "https"
        return text.unicodeScalars.split(whereSeparator: \.isGuaWhiteSpace).allSatisfy { word in
            word.ranges(of: "://".unicodeScalars).allSatisfy { range in
                let hasScheme = word[..<range.lowerBound].suffix(scheme.unicodeScalars.count).elementsEqual(scheme.unicodeScalars)
                return isAllowed((hasScheme ? scheme : "") + String(word[range.lowerBound...]), service: service)
            }
        }
    }
    
    private static func replacement(_ name: String?, in message: Message, hiddenLink: GuaMessageAction?) throws -> ServiceCard.Replacement {
        switch name {
        case "body":
            return .body
        case "quote":
            guard let html = message.formattedBody.flatMap({ html(beforeLastQuoteOf: $0, hiddenLink: hiddenLink) }) else {
                throw ServiceCardFormatError(field: "replaces")
            }
            return .quote(precedingHTML: html)
        default:
            throw ServiceCardFormatError(field: "replaces")
        }
    }
    
    /// Requires HTML that passed `strictDocument`. The HTML after the last quote passes `strictDocument` only when the quote is a
    /// top-level element, in which case the HTML before the quote is also well-formed.
    private static func html(beforeLastQuoteOf html: String, hiddenLink: GuaMessageAction?) -> String? {
        guard let start = html.range(of: "<blockquote>", options: [.backwards, .literal]),
              let end = html.range(of: "</blockquote>", options: .literal, range: start.upperBound..<html.endIndex),
              let rest = GuaMessageActionParser.strictDocument(String(html[end.upperBound...])),
              let elements = try? rest.getAllElements().map({ $0.tagNameNormal() }),
              fillerTags.isSuperset(of: elements),
              elements.count(where: { $0 == "a" }) == (hiddenLink == nil ? 0 : 1),
              GuaMessageActionParser.textContent(of: rest).trimmingGuaWhiteSpace().isIdentical(to: hiddenLink?.label ?? "") else {
            return nil
        }
        return String(html[..<start.lowerBound])
    }
}
