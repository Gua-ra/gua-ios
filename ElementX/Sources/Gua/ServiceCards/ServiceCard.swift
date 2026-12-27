//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// A card a service attached to its message under `global.gua.card`, already checked against the format's rules.
/// It has no buttons of its own: they are the ones kept by the `global.gua.actions` rules.
nonisolated struct ServiceCard: Hashable, Sendable {
    /// The part of the message that the card stands for.
    enum Replacement: Hashable, Sendable {
        case body
        /// Everything from the last quote on. The HTML before it stays on screen.
        case quote(precedingHTML: String)
    }
    
    struct Eyebrow: Hashable, Sendable {
        let icon: ServiceCardIcon?
        let text: String
    }
    
    /// The origin exactly as sent, which is what the approved list hashes.
    let service: String
    /// Names the current values of this card at the service. A card without it never refreshes.
    let ref: String?
    let replacement: Replacement
    let eyebrow: Eyebrow?
    let content: ServiceCardContent
    /// The URL, exactly as sent, of the message's button that pays.
    let pay: String?
}

/// Who sent a card, for which service and in which room. Approvals and connections are bound to all three.
nonisolated struct ServiceCardSource: Hashable, Codable, Sendable {
    let senderID: String
    let service: String
    let roomID: String
}

/// A card that passed the gate.
nonisolated struct ServiceCardMessage: Hashable, Sendable {
    let source: ServiceCardSource
    let card: ServiceCard
    /// The language its approval names, or nil for the app language.
    var locale: ServiceLocale?
    /// The sender's name in the room, by which the sign-in sheet names the service.
    var senderDisplayName: String?
    
    /// Asks the same service for another of its cards, such as one that has to be paid first.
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
