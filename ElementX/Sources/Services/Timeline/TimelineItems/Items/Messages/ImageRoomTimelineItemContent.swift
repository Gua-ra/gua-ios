//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import UniformTypeIdentifiers

nonisolated struct ImageRoomTimelineItemContent: Hashable {
    let filename: String
    var caption: String?
    var formattedCaption: AttributedString?
    /// The original textual representation of the formatted caption directly from the event (usually HTML code)
    var formattedCaptionHTMLString: String?
    
    let imageInfo: ImageInfoProxy
    let thumbnailInfo: ImageInfoProxy?
    
    var blurhash: String?
    var contentType: UTType?
    
    /// GUA FORK: the name to show or read out. A GIF is named after its title, and the extension is only there for other apps.
    var displayName: String {
        guard imageInfo.isAnimated || contentType == .gif,
              let match = filename.wholeMatch(of: /(.+)\.(?:webp|gif)/.ignoresCase()) else {
            return filename
        }
        return String(match.1)
    }
}
