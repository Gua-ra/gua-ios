//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Validated content of the `global.gua.card` field of a message. The buttons come from `global.gua.actions`.
nonisolated struct ServiceCard: Hashable, Sendable {
    enum Replacement: Hashable, Sendable {
        case body
        /// Replaces the last `<blockquote>` and everything after it. The preceding HTML is still rendered.
        case quote(precedingHTML: String)
    }
    
    struct Eyebrow: Hashable, Sendable {
        let icon: ServiceCardIcon?
        let text: String
    }
    
    /// Origin exactly as received. Approval hashes are computed from this string.
    let service: String
    /// Card identifier in service requests. Nil for a static card, which cannot be refreshed.
    let ref: String?
    let replacement: Replacement
    let eyebrow: Eyebrow?
    let content: ServiceCardContent
    /// URL of the payment button, exactly as received. Matches the `rawURL` of one of the message's actions.
    let pay: String?
}

/// Approvals are scoped to a sender and service, in one room or in all rooms. All approved sources of a service share one connection.
nonisolated struct ServiceCardSource: Hashable, Codable, Sendable {
    let senderID: String
    let service: String
    let roomID: String
}

/// A card accepted by `ServiceCardGate`.
nonisolated struct ServiceCardMessage: Hashable, Sendable {
    let source: ServiceCardSource
    let card: ServiceCard
    /// Approved service locale. Nil falls back to the app language.
    var locale: ServiceLocale?
    var senderDisplayName: String?
    
    func with(ref: String) -> ServiceCardMessage {
        ServiceCardMessage(source: source,
                           card: ServiceCard(service: card.service,
                                             ref: ref,
                                             replacement: card.replacement,
                                             eyebrow: card.eyebrow,
                                             content: card.content,
                                             pay: card.pay),
                           locale: locale,
                           senderDisplayName: senderDisplayName)
    }
}
