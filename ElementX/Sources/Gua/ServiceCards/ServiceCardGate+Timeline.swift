//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

extension ServiceCards {
    /// Nil without approvals, so no message is searched for cards. A room that becomes encrypted later needs a new gate.
    func gate(for roomProxy: JoinedRoomProxyProtocol) -> ServiceCardGate? {
        guard !approvals.isEmpty else { return nil }
        return ServiceCardGate(approvals: approvals,
                               ownUserID: roomProxy.ownUserID,
                               roomID: roomProxy.id,
                               isRoomEncrypted: roomProxy.infoPublisher.value.isEncrypted)
    }
}

nonisolated extension ServiceCardGate {
    func message(of eventItemProxy: EventTimelineItemProxy, authenticity: EncryptionAuthenticity?) -> ServiceCardMessage? {
        message(senderID: eventItemProxy.sender.id,
                senderDisplayName: eventItemProxy.sender.displayName,
                isOutgoing: eventItemProxy.isOwn,
                authenticity: authenticity,
                eventJSON: eventItemProxy.latestJSON)
    }
}

nonisolated extension TextRoomTimelineItemContent {
    /// Leaves out of the bubble what the card stands for. Copy, reply previews and search read `body` and `formattedBody`, which stay.
    func addingServiceCard(_ message: ServiceCardMessage?, attributedStringBuilder: AttributedStringBuilderProtocol) -> Self {
        guard let message else { return self }
        
        var content = self
        switch message.card.replacement {
        case .body:
            content.formattedBodyWithoutFallback = AttributedString()
        case .quote(let precedingHTML):
            guard formattedBody != nil, let precedingBody = attributedStringBuilder.fromHTML(precedingHTML) else {
                return self
            }
            content.formattedBodyWithoutFallback = precedingBody.trimmingTrailingWhitespace().keepingAmountsTogether
        }
        content.serviceCard = message
        return content
    }
}

private nonisolated extension AttributedString {
    func trimmingTrailingWhitespace() -> AttributedString {
        let end = characters.lastIndex { !$0.isWhitespace }.map { characters.index(after: $0) } ?? startIndex
        return AttributedString(self[..<end])
    }
}
