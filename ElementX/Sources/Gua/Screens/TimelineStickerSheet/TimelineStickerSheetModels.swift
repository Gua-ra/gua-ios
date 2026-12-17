//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

enum TimelineStickerSheetViewAction {
    case save
    case toggleFavourite
}

enum TimelineStickerSheetAlert: Hashable {
    case limitReached
    case updateFailed
}

struct TimelineStickerSheetViewState: BindableState {
    let image: StickerImage
    var isFavourite = false
    var isSaved = false
    var packName: String?
    
    var bindings = TimelineStickerSheetViewStateBindings()
}

struct TimelineStickerSheetViewStateBindings {
    var alertInfo: AlertInfo<TimelineStickerSheetAlert>?
}

extension TimelineViewState {
    func isStickerHidden(_ sticker: StickerRoomTimelineItem) -> Bool {
        hideTimelineMedia && !sticker.isOutgoing && !isStickerRevealed(sticker)
    }
    
    func isStickerRevealed(_ item: EventBasedTimelineItemProtocol) -> Bool {
        item.id.eventID.map(revealedStickerEventIDs.contains) ?? false
    }
    
    /// The image Save to my stickers would add, or nil when the sticker doesn't offer it.
    func savableSticker(for item: RoomTimelineItemProtocol) -> StickerImage? {
        guard let savedStickerURLs,
              let sticker = item as? StickerRoomTimelineItem,
              !isStickerHidden(sticker),
              let image = TimelineStickerSheetViewModel.image(for: sticker),
              !savedStickerURLs.contains(image.url) else {
            return nil
        }
        return image
    }
}
