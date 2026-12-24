//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import UIKit

nonisolated struct TextRoomTimelineItemContent: Hashable {
    let body: String
    var formattedBody: AttributedString?
    /// The original textual representation of the formatted body directly from the event (usually HTML code)
    var formattedBodyHTMLString: String?
    // GUA FORK: URL buttons, and the body without the link they replace, which only the bubble shows.
    var actions: [GuaMessageAction] = []
    var formattedBodyWithoutFallback: AttributedString?
    // GUA FORK: the card that stands for the part of the body which `formattedBodyWithoutFallback` leaves out.
    var serviceCard: ServiceCardMessage?
}
