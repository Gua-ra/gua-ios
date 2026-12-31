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
        /// The last quote and everything after it. The HTML before it stays on screen.
        case quote(precedingHTML: String)
    }
    
    struct Eyebrow: Hashable, Sendable {
        let icon: ServiceCardIcon?
        let text: String
    }
    
    /// Origin exactly as received. Approval hashes are computed from this string.
    let service: String
    /// Identifies the card in requests to the service. Nil for a card without current values.
    let ref: String?
    let replacement: Replacement
    let eyebrow: Eyebrow?
    let content: ServiceCardContent
    /// URL of the payment button, exactly as received. Matches the `rawURL` of one of the message's actions.
    let pay: String?
}

/// An approval is for one sender and service, in one room or in every room. All approved sources of a service share its connection.
nonisolated struct ServiceCardSource: Hashable, Codable, Sendable {
    let senderID: String
    let service: String
    let roomID: String
}

/// A card accepted by `ServiceCardGate`.
nonisolated struct ServiceCardMessage: Hashable, Sendable {
    let source: ServiceCardSource
    let card: ServiceCard
    /// The approved service locale. Nil uses the app language.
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
