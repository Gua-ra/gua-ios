//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

/// Decides which cards may be drawn. Today the list comes with the build; a signed remote list can take its place.
nonisolated protocol ServiceCardApprovalsProtocol: Sendable {
    /// Without any approval the feature is off, and no message is searched for cards.
    var isEmpty: Bool { get }
    
    func isApproved(_ source: ServiceCardSource) -> Bool
    
    /// The language the approval names for the cards of `source`, or nil for the app language.
    func locale(for source: ServiceCardSource) -> ServiceLocale?
}

nonisolated extension ServiceCardApprovalsProtocol {
    func locale(for source: ServiceCardSource) -> ServiceLocale? {
        nil
    }
}

/// A language the app ships, in which everything around a service's cards is shown whatever the app language: the
/// app's own texts, dates, times and amounts, and what VoiceOver speaks.
nonisolated struct ServiceLocale: Hashable, Sendable {
    /// The name of its `.lproj` folder, which is also its language tag.
    let language: String
    
    var locale: Locale {
        Locale(identifier: language)
    }
    
    /// Nil for a language the app does not ship, so that the app's own texts never mix two languages.
    init?(_ tag: String) {
        let parts = tag.split { $0 == "-" || $0 == "_" }.map { $0.lowercased() }
        switch parts.first {
        case "en", "es", "fr":
            language = parts[0]
        // The app ships Brazilian Portuguese only.
        case "pt" where parts.dropFirst().first == "br":
            language = "pt-BR"
        default:
            return nil
        }
    }
}

/// SHA-256 hashes of a sender, a service and a room, so the list names none of them.
nonisolated struct ServiceCardApprovedList: ServiceCardApprovalsProtocol {
    /// Stands for every room.
    static let anyRoom = "*"
    
    /// The language each approval names, if any.
    private let entries: [String: ServiceLocale?]
    
    var isEmpty: Bool {
        entries.isEmpty
    }
    
    /// - Parameter list: Lower-case hex hashes separated by commas, each optionally followed by ":" and a language. An
    ///   unshipped language still approves, in the app language, so no connection is lost to it. Anything else approves nothing.
    init(_ list: String?) {
        var entries: [String: ServiceLocale?] = [:]
        for entry in (list ?? "").split(separator: ",") {
            let parts = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let hash = String(parts[0])
            guard Self.isHash(hash) else { continue }
            let locale = parts.count > 1 ? ServiceLocale(String(parts[1])) : nil
            // A repeated hash keeps the first language it names.
            entries[hash] = .some((entries[hash] ?? nil) ?? locale)
        }
        self.entries = entries
    }
    
    func isApproved(_ source: ServiceCardSource) -> Bool {
        matchingHashes(of: source).contains(where: entries.keys.contains)
    }
    
    /// The entry of the room wins over the one of every room.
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

/// Finds the card of a message of one room, when the message may show one.
nonisolated struct ServiceCardGate: Sendable {
    let approvals: ServiceCardApprovalsProtocol
    let ownUserID: String
    let roomID: String
    let isRoomEncrypted: Bool
    
    /// - Parameter eventJSON: The latest edit of the message, or the message itself. Nil for a local echo.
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
    
    /// `isAlarming` is no substitute: it accepts devices that the sender never signed.
    private static func isAccepted(_ authenticity: EncryptionAuthenticity?) -> Bool {
        switch authenticity {
        // Restored keys leave old messages without a guarantee, and a card only displays text.
        case nil, .unverifiedIdentity, .notGuaranteed: true
        case .unsignedDevice, .unknownDevice, .verificationViolation, .mismatchedSender, .sentInClear: false
        }
    }
}
