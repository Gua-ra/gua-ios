//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing
import UIKit

struct ServiceCardTimelineItemTests {
    private let builder = AttributedStringBuilder(cacheKey: "ServiceCardTimelineItemTests", mentionBuilder: MentionBuilder())
    
    @Test
    func aCardForTheWholeMessageLeavesNoText() throws {
        let content = try content(of: "places")
        
        #expect(content.serviceCard?.card.content.title == "Pottery class")
        #expect(!content.hasBubbleBody)
        #expect(content.actions.map(\.label) == ["Pay", "View class"])
        #expect(content.body.contains("Places for Pottery class"), "Copy, replies and search keep the text.")
        #expect(content.formattedBody.map { String($0.characters) }?.contains("All tickets") == true)
    }
    
    @Test
    func aCardForTheQuoteLeavesTheTextBeforeIt() throws {
        let content = try content(of: "confirmation")
        let shown = try #require(content.formattedBodyWithoutFallback)
        
        #expect(content.serviceCard?.card.content.title == "Pottery class · Adults")
        #expect(String(shown.characters).hasSuffix("I recorded the payment of R$\u{00A0}1.550,00."))
        #expect(!String(shown.characters).contains("POTTERY"))
        #expect(content.hasBubbleBody)
        #expect(content.formattedBody.map { String($0.characters) }?.contains("POTTERY") == true)
    }
    
    @Test(arguments: ["no title", "a link to another site", "text after the quote"])
    func aRefusedCardChangesNothing(name: String) throws {
        let withGate = try content(of: name)
        #expect(withGate.serviceCard == nil)
        #expect(try withGate == content(of: name, gate: nil))
        #expect(!withGate.actions.isEmpty)
    }
    
    @Test
    func theTextAboveACardStopsGrowing() {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)
        let maximum = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        var amount = AttributedString("R$ 9,99")
        amount.uiKit.font = .boldSystemFont(ofSize: maximum + 10)
        var small = AttributedString(" today")
        small.uiKit.font = .systemFont(ofSize: 12)
        
        let limited = (amount + small).limitingFonts(to: .serviceCardMaximum)
        let fonts = limited.runs.compactMap(\.uiKit.font)
        
        #expect(fonts.map(\.pointSize) == [maximum, 12])
        #expect(fonts.first?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
    }
    
    @Test
    func theGateDecides() throws {
        #expect(try content(of: "places", gate: nil).serviceCard == nil)
        #expect(try content(of: "places", gate: gate(isRoomEncrypted: false)).serviceCard == nil)
        #expect(try content(of: "places", isOwn: true).serviceCard == nil)
        #expect(try content(of: "places", shield: .red(code: .unsignedDevice)).serviceCard == nil)
        #expect(try content(of: "places", shield: .red(code: .sentInClear)).serviceCard == nil)
        #expect(try content(of: "places", shield: .grey(code: .authenticityNotGuaranteed)).serviceCard != nil)
    }
    
    @Test
    func aRoomGetsAGateOnlyWithApprovals() throws {
        let room = JoinedRoomProxyMock(.init(id: "!room:example.org", isEncrypted: true))
        #expect(ServiceCards.mock().gate(for: room) == nil)
        
        let gate = try #require(ServiceCards.mock(approvals: ServiceCardApprovedList(ServiceCardFixtures.shared.approval.entry)).gate(for: room))
        #expect(gate.roomID == "!room:example.org")
        #expect(gate.isRoomEncrypted)
        #expect(gate.ownUserID == room.ownUserID)
        
        let unencryptedRoom = JoinedRoomProxyMock(.init(id: "!room:example.org", isEncrypted: false))
        #expect(ServiceCards.mock(approvals: ServiceCardApprovedList(ServiceCardFixtures.shared.approval.entry)).gate(for: unencryptedRoom)?.isRoomEncrypted == false)
    }
    
    // MARK: - Private
    
    private func gate(isRoomEncrypted: Bool = true) -> ServiceCardGate {
        let approval = ServiceCardFixtures.shared.approval
        return ServiceCardGate(approvals: ServiceCardApprovedList(approval.entry), ownUserID: "@me:example.org", roomID: approval.room, isRoomEncrypted: isRoomEncrypted)
    }
    
    private func content(of name: String, isOwn: Bool = false, shield: ShieldState = .none) throws -> TextRoomTimelineItemContent {
        try content(of: name, gate: gate(), isOwn: isOwn, shield: shield)
    }
    
    private func content(of name: String, gate: ServiceCardGate?, isOwn: Bool = false, shield: ShieldState = .none) throws -> TextRoomTimelineItemContent {
        let factory = RoomTimelineItemFactory(userID: "@me:example.org",
                                              attributedStringBuilder: builder,
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: "@me:example.org"),
                                              serviceCardGate: gate)
        let item = factory.buildTimelineItem(for: makeItem(ServiceCardFixtures.content(name), isOwn: isOwn, shield: shield), isDM: false)
        return try #require(item as? TextRoomTimelineItem).content
    }
    
    private func makeItem(_ content: ElementX.JSONValue, isOwn: Bool, shield: ShieldState) -> EventTimelineItemProxy {
        let lazyProvider = LazyTimelineItemProviderSDKMock()
        lazyProvider.containsOnlyEmojisReturnValue = false
        lazyProvider.getShieldsStrictReturnValue = shield
        lazyProvider.latestJsonReturnValue = ServiceCardFixtures.eventJSON(content)
        
        let body = content.objectValue?["body"]?.stringValue ?? ""
        let formattedBody = content.objectValue?["formatted_body"]?.stringValue.map { FormattedBody(format: .html, body: $0) }
        let message = MessageContent(msgType: .text(content: .init(body: body, formatted: formattedBody)), body: body, isEdited: false, mentions: nil)
        let item = EventTimelineItem(isRemote: true,
                                     eventOrTransactionId: .eventId(eventId: "$event"),
                                     sender: ServiceCardFixtures.shared.approval.sender,
                                     senderProfile: .pending,
                                     forwarder: nil,
                                     forwarderProfile: nil,
                                     isOwn: isOwn,
                                     isEditable: false,
                                     content: .msgLike(content: .init(kind: .message(content: message), inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
                                     reactions: [],
                                     eventTypeRaw: nil,
                                     timestamp: 0,
                                     localSendState: nil,
                                     editSendState: nil,
                                     redactionSendState: nil,
                                     redactionReason: nil,
                                     localCreatedAt: nil,
                                     readReceipts: [:],
                                     origin: nil,
                                     canBeRepliedTo: true,
                                     lazyProvider: lazyProvider)
        return EventTimelineItemProxy(item: item, uniqueID: .init("0"))
    }
}
