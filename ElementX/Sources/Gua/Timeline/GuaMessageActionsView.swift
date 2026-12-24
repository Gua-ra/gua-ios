//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct GuaMessageActionButton: View {
    /// Medium buttons pad 7pt above and below the label, so this keeps each touch target at 44pt.
    private static let minimumLabelHeight: CGFloat = 30
    
    let label: String
    var icon: KeyPath<CompoundIcons, Image> = \.popOut
    let kind: CompoundButtonStyle.Kind
    /// Off for a copy that only measures the natural width of the button.
    var fillsWidth = true
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Label(label, icon: icon)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: Self.minimumLabelHeight)
                // The grid of a bubble offers the height of a single line, which would cut off a label that needs two.
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.compound(kind, size: .medium))
    }
}

struct GuaMessageActionsView: View {
    @Environment(\.openURL) private var openURL
    
    let actions: [GuaMessageAction]
    var fillsWidth = true
    
    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(actions.enumerated()), id: \.element.rawURL) { index, action in
                GuaMessageActionButton(label: action.label, kind: index == 0 ? .primary : .secondary, fillsWidth: fillsWidth) {
                    openURL(action.urlToOpen)
                }
                .accessibilityAddTraits(.isLink)
            }
        }
    }
}

struct GuaMessageActionsStack<MessageBody: View>: View {
    let actions: [GuaMessageAction]
    @ViewBuilder let messageBody: MessageBody
    
    var body: some View {
        // A body that renders nothing adds no subview, so no spacing is left above the buttons.
        TimelineBubbleLayout(spacing: 8) {
            messageBody
            GuaMessageActionsView(actions: actions)
                // The bubble is one accessibility element: the labels join its text and its named actions open them.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(actions.map(\.label).joined(separator: ", "))
                .timelineBubbleLayoutSize(.bubbleWidth(mode: .rendering))
            // Widens the bubble only as far as the buttons' natural width.
            GuaMessageActionsView(actions: actions, fillsWidth: false)
                .timelineBubbleLayoutSize(.bubbleWidth(mode: .layout))
                .hidden()
                .accessibilityHidden(true)
        }
    }
}

struct GuaMessageActionsView_Previews: PreviewProvider, TestablePreview {
    static let viewModel = TimelineViewModel.mock
    
    static var previews: some View {
        bubbles
            .previewDisplayName("Light")
        bubbles
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Dark")
    }
    
    static var bubbles: some View {
        VStack(alignment: .leading, spacing: 20) {
            TextRoomTimelineView(timelineItem: textItem(html: "<strong>Autumn programme</strong><br>Total: <strong>$10.00</strong><br><a href=\"https://craft.example.org/programme/pottery\">View programme</a>",
                                                        actions: [("View programme", "https://craft.example.org/programme/pottery")]))
            
            TextRoomTimelineView(timelineItem: textItem(html: "Shipped: <a href=\"https://shop.example.org/orders/42\">order</a>, <a href=\"https://shop.example.org/track/42\">tracking</a>, <a href=\"https://shop.example.org/help\">help</a>.",
                                                        actions: [("Track parcel", "https://shop.example.org/track/42"),
                                                                  ("View order", "https://shop.example.org/orders/42"),
                                                                  ("Get help", "https://shop.example.org/help")]))
            
            TextRoomTimelineView(timelineItem: textItem(html: "<a href=\"https://shop.example.org/orders/42\">View order</a>",
                                                        actions: [("View order", "https://shop.example.org/orders/42")]))
            
            NoticeRoomTimelineView(timelineItem: noticeItem(html: "Build finished<br><a href=\"https://ci.example.org/builds/7\">View build</a>",
                                                            actions: [("View build", "https://ci.example.org/builds/7")]))
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        .environmentObject(viewModel.context)
    }
    
    private static func textItem(html: String, actions: [(label: String, url: String)]) -> TextRoomTimelineItem {
        let content = TextRoomTimelineItemContent(body: "", formattedBody: builder.fromHTML(html), formattedBodyHTMLString: html)
        
        return TextRoomTimelineItem(id: .randomEvent,
                                    timestamp: .mock,
                                    isOutgoing: false,
                                    isEditable: false,
                                    canBeRepliedTo: true,
                                    sender: .init(id: "@craft:example.org", displayName: "Craft"),
                                    content: content.addingGuaMessageActions(latestJSON: eventJSON(msgType: "m.text", html: html, actions: actions)))
    }
    
    private static func noticeItem(html: String, actions: [(label: String, url: String)]) -> NoticeRoomTimelineItem {
        let content = NoticeRoomTimelineItemContent(body: "", formattedBody: builder.fromHTML(html), formattedBodyHTMLString: html)
        
        return NoticeRoomTimelineItem(id: .randomEvent,
                                      timestamp: .mock,
                                      isOutgoing: false,
                                      isEditable: false,
                                      canBeRepliedTo: true,
                                      sender: .init(id: "@ci:example.org", displayName: "CI"),
                                      content: content.addingGuaMessageActions(latestJSON: eventJSON(msgType: "m.notice", html: html, actions: actions)))
    }
    
    private static var builder: AttributedStringBuilder {
        AttributedStringBuilder(cacheKey: "preview", mentionBuilder: MentionBuilder())
    }
    
    private static func eventJSON(msgType: String, html: String, actions: [(label: String, url: String)]) -> String? {
        let messageContent: [String: Any] = ["msgtype": msgType,
                                             "body": "",
                                             "format": "org.matrix.custom.html",
                                             "formatted_body": html,
                                             GuaMessageActionParser.contentKey: actions.map { ["type": "open_url", "label": $0.label, "url": $0.url] }]
        return (try? JSONSerialization.data(withJSONObject: ["content": messageContent])).flatMap { String(data: $0, encoding: .utf8) }
    }
}
