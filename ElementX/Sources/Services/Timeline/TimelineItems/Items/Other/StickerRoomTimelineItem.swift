//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import UIKit

nonisolated struct StickerRoomTimelineItem: EventBasedTimelineItemProtocol, Equatable {
    let id: TimelineItemIdentifier
    let body: String
    let timestamp: Date
    let isOutgoing: Bool
    let isEditable: Bool
    let canBeRepliedTo: Bool
    
    let sender: TimelineItemSender
    
    let imageInfo: ImageInfoProxy
    
    var blurhash: String?
    
    var properties = RoomTimelineItemProperties()
    
    /// The same test LoadableImage uses to decide what the Play GIFs setting holds on its first frame.
    var isAnimated: Bool {
        imageInfo.isAnimated || imageInfo.source.mimeType == "image/gif"
    }
}
