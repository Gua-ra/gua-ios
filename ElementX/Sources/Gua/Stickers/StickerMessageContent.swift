//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

nonisolated enum StickerRelation: Hashable, Sendable {
    case reply(eventID: String)
    /// Replies to the thread's latest event as a fallback, as the composer does for text.
    case thread(rootEventID: String, latestEventID: String)
    /// A reply to a chosen event of a thread, which thread-aware clients show as a reply.
    case threadReply(rootEventID: String, eventID: String)
}

nonisolated struct StickerMessageContent: Hashable, Sendable {
    static let eventType = "m.sticker"
    static let defaultBody = "Sticker"
    
    let image: StickerImage
    let relation: StickerRelation?
    
    var json: JSONValue {
        var fields: [String: JSONValue] = ["body": .string(image.body ?? Self.defaultBody), "url": .string(image.url)]
        fields["info"] = image.info?.json ?? .object([:])
        
        switch relation {
        case .reply(let eventID):
            fields["m.relates_to"] = .object(["m.in_reply_to": .object(["event_id": .string(eventID)])])
        case .thread(let rootEventID, let latestEventID):
            fields["m.relates_to"] = Self.threadRelation(rootEventID: rootEventID, inReplyTo: latestEventID, isFallingBack: true)
        case .threadReply(let rootEventID, let eventID):
            fields["m.relates_to"] = Self.threadRelation(rootEventID: rootEventID, inReplyTo: eventID, isFallingBack: false)
        case .none:
            break
        }
        return .object(fields)
    }
    
    private static func threadRelation(rootEventID: String, inReplyTo eventID: String, isFallingBack: Bool) -> JSONValue {
        .object(["event_id": .string(rootEventID),
                 "is_falling_back": .bool(isFallingBack),
                 "m.in_reply_to": .object(["event_id": .string(eventID)]),
                 "rel_type": .string("m.thread")])
    }
}
