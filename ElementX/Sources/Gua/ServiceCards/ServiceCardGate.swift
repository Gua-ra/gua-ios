//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

nonisolated protocol ServiceCardApprovalsProtocol: Sendable {
    var isEmpty: Bool { get }
    
    func isApproved(_ source: ServiceCardSource) -> Bool
    
    /// Nil uses the app language.
    func locale(for source: ServiceCardSource) -> ServiceLocale?
}

nonisolated extension ServiceCardApprovalsProtocol {
    func locale(for source: ServiceCardSource) -> ServiceLocale? {
        nil
    }
}

/// The locale of a service card can differ from the app language.
nonisolated struct ServiceLocale: Hashable, Sendable {
    /// Language tag, identical to the name of the `.lproj` folder.
    let language: String
    
    var locale: Locale {
        Locale(identifier: language)
    }
    
    /// Nil for a language that the app does not ship, to avoid mixing two languages.
    init?(_ tag: String) {
        let parts = tag.split { $0 == "-" || $0 == "_" }.map { $0.lowercased() }
        switch parts.first {
        case "en", "es", "fr":
            language = parts[0]
        // Brazilian Portuguese is the only shipped variant.
        case "pt" where parts.dropFirst().first == "br":
            language = "pt-BR"
        default:
            return nil
        }
    }
}

nonisolated struct ServiceCardApprovedList: ServiceCardApprovalsProtocol {
    /// Replaces the room ID in a hash that approves every room.
    static let anyRoom = "*"
    
    /// Approved service locale by hash. Nil when the approval sets no supported locale.
    private let entries: [String: ServiceLocale?]
    
    var isEmpty: Bool {
        entries.isEmpty
    }
    
    /// - Parameter list: Comma-separated hashes in lower-case hex, each with an optional `:language` suffix.
    ///   A hash with an unshipped language is a valid approval and uses the app language. Other invalid entries are ignored.
    init(_ list: String?) {
        var entries: [String: ServiceLocale?] = [:]
        for entry in (list ?? "").split(separator: ",") {
            let parts = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let hash = String(parts[0])
            guard Self.isHash(hash) else { continue }
            let locale = parts.count > 1 ? ServiceLocale(String(parts[1])) : nil
            // For a repeated hash, keep the first valid language.
            entries[hash] = .some((entries[hash] ?? nil) ?? locale)
        }
        self.entries = entries
    }
    
    func isApproved(_ source: ServiceCardSource) -> Bool {
        matchingHashes(of: source).contains(where: entries.keys.contains)
    }
    
    /// The locale approved for the room takes precedence over the locale approved for every room.
    func locale(for source: ServiceCardSource) -> ServiceLocale? {
        matchingHashes(of: source).lazy.compactMap { entries[$0] ?? nil }.first
    }
    
    private func matchingHashes(of source: ServiceCardSource) -> [String] {
        [source.roomID, Self.anyRoom].map { Self.hash(senderID: source.senderID, service: source.service, roomID: $0) }
    }
    
    static func hash(senderID: String, service: String, roomID: String) -> String {
        SHA256.hash(data: Data([senderID, service, roomID].joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
    
    private static func isHash(_ entry: String) -> Bool {
        entry.utf8.count == 64 && entry.utf8.allSatisfy { "0123456789abcdef".utf8.contains($0) }
    }
}

nonisolated struct ServiceCardGate: Sendable {
    let approvals: ServiceCardApprovalsProtocol
    let ownUserID: String
    let roomID: String
    let isRoomEncrypted: Bool
    
    /// - Parameter eventJSON: Latest edit, or the original event. Nil for a local echo.
    func message(senderID: String,
                 senderDisplayName: String? = nil,
                 isOutgoing: Bool,
                 authenticity: EncryptionAuthenticity?,
                 eventJSON: @autoclosure () -> String?) -> ServiceCardMessage? {
        guard !approvals.isEmpty, isRoomEncrypted, !isOutgoing, senderID != ownUserID,
              Self.isAccepted(authenticity),
              let card = eventJSON().flatMap(ServiceCardParser.parse) else {
            return nil
        }
        
        let source = ServiceCardSource(senderID: senderID, service: card.service, roomID: roomID)
        guard approvals.isApproved(source) else { return nil }
        return ServiceCardMessage(source: source, card: card, locale: approvals.locale(for: source), senderDisplayName: senderDisplayName)
    }
    
    /// Do not use `isAlarming` here. It is false for devices that the sender did not sign.
    private static func isAccepted(_ authenticity: EncryptionAuthenticity?) -> Bool {
        switch authenticity {
        // `notGuaranteed` includes old messages decrypted with restored keys. Accepted because a card only displays text.
        case nil, .unverifiedIdentity, .notGuaranteed: true
        case .unsignedDevice, .unknownDevice, .verificationViolation, .mismatchedSender, .sentInClear: false
        }
    }
}
