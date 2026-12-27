//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// How a timeline item takes part in an active multi-selection, for accessibility purposes.
enum TimelineItemAccessibilityMessageSelection {
    /// No selection is active, the item offers its regular message actions.
    case none
    /// A selection is active, the item acts as a toggle when it can be selected.
    case selecting(isSelected: Bool, selectedCount: Int)
}

private struct TimelineItemAccessibilityModifier: ViewModifier {
    @Environment(\.openURL) private var openURL
    
    let timelineItem: RoomTimelineItemProtocol
    let selection: TimelineItemAccessibilityMessageSelection
    let action: () -> Void
    
    private var isSelecting: Bool {
        if case .selecting = selection {
            return true
        }
        return false
    }
    
    func body(content: Content) -> some View {
        switch timelineItem {
        case is PollRoomTimelineItem:
            // The answers stay traversable on their own, unless the whole poll acts as a selection toggle.
            if isSelecting {
                interactions(for: content.accessibilityElement(children: .combine))
            } else {
                interactions(for: content)
            }
        // A gallery is a container so that each of its attachments can be focussed on its own.
        // Everything that isn't an attachment is announced when entering it, as the caption and
        // the send info are hidden where they're shown to avoid being read twice.
        case let timelineItem as GalleryRoomTimelineItem:
            interactions(for: content
                .accessibilityElement(children: isSelecting ? .combine : .contain)
                .accessibilityLabel { _ in
                    Text(timelineItem.sender.displayName ?? timelineItem.sender.id.guaDisplayHandle)
                    if let caption = timelineItem.content.caption, !caption.isBlank {
                        Text(caption)
                    }
                    Text(timelineItem.localizedSendInfo)
                })
        // GUA FORK: a card's values and buttons stay separate, unless the message acts as a selection toggle.
        case let timelineItem as EventBasedTimelineItemProtocol where timelineItem.serviceCard != nil && !isSelecting:
            interactions(for: content
                .accessibilityElement(children: .contain)
                .accessibilityLabel(timelineItem.sender.displayName ?? timelineItem.sender.id.guaDisplayHandle))
        case let timelineItem as EventBasedTimelineItemProtocol:
            interactions(for: content
                .accessibilityRepresentation {
                    VStack(spacing: 8) {
                        Text(timelineItem.sender.displayName ?? timelineItem.sender.id.guaDisplayHandle)
                        content
                    }
                }
                .accessibilityElement(children: .combine))
        default:
            content
                .accessibilityElement(children: .combine)
        }
    }
    
    /// Offers the message actions, or turns the item into a selection toggle while selecting.
    @ViewBuilder
    private func interactions(for view: some View) -> some View {
        switch selection {
        case .none:
            view
                .accessibilityActions {
                    Button(L10n.commonMessageActions) {
                        action()
                    }
                    
                    // GUA FORK: the bubble is a single element, so its URL buttons are offered as named actions; a card's are elements
                    // of their own. SwiftUI offers these actions last to first, so the buttons are listed in reverse to be read as drawn.
                    ForEach((timelineItem.serviceCard == nil ? timelineItem.guaMessageActions : []).reversed(), id: \.rawURL) { messageAction in
                        Button(messageAction.label) {
                            openURL(messageAction.urlToOpen)
                        }
                    }
                }
        case .selecting(let isSelected, let selectedCount):
            if let item = timelineItem as? EventBasedTimelineItemProtocol, item.isForwardable {
                view
                    .accessibilityLabel { label in
                        Text(L10n.screenRoomSelectionCount(selectedCount))
                        label
                    }
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction(.default, action)
            } else {
                // Items that can't be selected are inert while selecting.
                view
            }
        }
    }
}

extension View {
    func timelineItemAccessibility(_ timelineItem: RoomTimelineItemProtocol,
                                   selection: TimelineItemAccessibilityMessageSelection = .none,
                                   action: @escaping () -> Void) -> some View {
        modifier(TimelineItemAccessibilityModifier(timelineItem: timelineItem, selection: selection, action: action))
    }
}
