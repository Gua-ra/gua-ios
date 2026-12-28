//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import SwiftUI
import Testing
import UIKit

@MainActor
final class MessageMenuTests {
    @Test
    func quickReactionsStartWithTheGuaSet() throws {
        let actions = try #require(makeActions(for: makeTextItem(isOutgoing: false)))
        
        #expect(actions.reactions.map { Array($0.key.unicodeScalars).map(\.value) } == [[0x2764, 0xFE0F], [0x1F44D, 0xFE0F], [0x1F44E, 0xFE0F], [0x1F602], [0x203C, 0xFE0F], [0x2753, 0xFE0F]])
    }
    
    @Test
    func frequentlyUsedReactionsFollowWithoutDuplicates() throws {
        let emojiProvider = EmojiProviderStub(frequentlyUsed: ["🔥", "❤️", "🙏", "😮", "😢", "🎉", "🥳"])
        let actions = try #require(makeActions(for: makeTextItem(isOutgoing: false), emojiProvider: emojiProvider))
        
        #expect(actions.reactions.map(\.key) == ["❤️", "👍️", "👎️", "😂", "‼️", "❓\u{FE0F}", "🔥", "🙏", "😮", "😢"])
    }
    
    @Test
    func noReactionsInThePinnedTimeline() throws {
        let actions = try #require(makeActions(for: makeTextItem(isOutgoing: false), timelineKind: .pinned))
        
        #expect(actions.reactions.isEmpty)
    }
    
    @Test
    func incomingTextMessage() throws {
        let item = makeTextItem(isOutgoing: false)
        let actions = try #require(makeActions(for: item))
        let sections = MessageMenuSections(actions: actions.actions + actions.secondaryActions)
        
        #expect(sections.primary == [.reply(isThread: false), .copy, .select, .translate, .forward(itemID: item.id)])
        #expect(sections.more == [.pin, .copyPermalink, .report])
        #expect(sections.destructive == [])
    }
    
    @Test
    func outgoingTextMessage() throws {
        let item = makeTextItem(isOutgoing: true)
        let actions = try #require(makeActions(for: item))
        let sections = MessageMenuSections(actions: actions.actions + actions.secondaryActions)
        
        #expect(sections.primary == [.reply(isThread: false), .copy, .select, .translate, .edit, .forward(itemID: item.id)])
        #expect(sections.more == [.pin, .copyPermalink])
        #expect(sections.destructive == [.redact(isMedia: false)])
    }
    
    @Test
    func mediaWithCaptionHasNoSelect() throws {
        let item = try #require(TimelineFixtures.mediaChunk[5] as? EventBasedTimelineItemProtocol)
        let actions = try #require(makeActions(for: item))
        let sections = MessageMenuSections(actions: actions.actions + actions.secondaryActions)
        
        #expect(!sections.primary.contains(.select))
        #expect(sections.primary.first == .reply(isThread: false))
        #expect(sections.primary.contains(.copyCaption))
        #expect(sections.primary.contains(.editCaption))
        #expect(sections.more.last == .removeCaption)
        #expect(sections.destructive == [.redact(isMedia: false)])
    }
    
    @Test
    func viewSourceAndThreadsGoUnderMore() throws {
        let actions = try #require(makeActions(for: makeTextItem(isOutgoing: false), isViewSourceEnabled: true, areThreadsEnabled: true))
        let sections = MessageMenuSections(actions: actions.actions + actions.secondaryActions)
        
        #expect(sections.more == [.replyInThread, .pin, .copyPermalink, .viewSource, .report])
    }
    
    @Test
    func everyActionHasAPlaceExceptReactions() {
        let itemID = TimelineItemIdentifier.randomEvent
        let actions: [TimelineItemMenuAction] = [.copy, .translate, .copyCaption, .edit, .addCaption, .editCaption, .removeCaption, .editPoll,
                                                 .copyPermalink, .redact(isMedia: false), .reply(isThread: false), .replyInThread, .forward(itemID: itemID),
                                                 .viewSource, .report, .endPoll(pollStartID: "poll"), .pin, .unpin,
                                                 .viewInRoomTimeline, .downloadMedia, .select]
        
        #expect(actions.allSatisfy { $0.messageMenuPlacement != nil })
        #expect(TimelineItemMenuAction.react.messageMenuPlacement == nil)
        #expect(TimelineItemMenuAction.toggleReaction(key: "❤️").messageMenuPlacement == nil)
    }
    
    private let container = CGRect(x: 0, y: 60, width: 400, height: 760)
    
    @Test
    func bubbleWithRoomStaysWhereItWas() {
        let source = CGRect(x: 16, y: 300, width: 250, height: 80)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: false, container: container,
                                       reactionBarSize: CGSize(width: 330, height: 56), detailsSize: CGSize(width: 250, height: 200))
        
        #expect(layout.bubbleFrame == source)
        #expect(layout.reactionBarFrame == CGRect(x: 16, y: 236, width: 330, height: 56))
        #expect(layout.detailsFrame == CGRect(x: 16, y: 388, width: 250, height: 200))
    }
    
    @Test
    func bubbleNearTheTopMovesDownForTheReactions() {
        let source = CGRect(x: 16, y: 70, width: 250, height: 80)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: false, container: container,
                                       reactionBarSize: CGSize(width: 330, height: 56), detailsSize: nil)
        
        #expect(layout.bubbleFrame.minY == CGFloat(60 + 56 + 8))
        #expect(layout.reactionBarFrame?.minY == 60)
        #expect(layout.detailsFrame == nil)
    }
    
    @Test
    func outgoingBubbleNearTheBottomMovesUpAndAlignsTrailing() {
        let source = CGRect(x: 200, y: 760, width: 180, height: 44)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: true, container: container,
                                       reactionBarSize: CGSize(width: 330, height: 56), detailsSize: CGSize(width: 250, height: 300))
        
        #expect(layout.bubbleFrame.maxY == container.maxY - 300 - 8)
        #expect(layout.detailsFrame?.maxX == source.maxX)
        #expect(layout.reactionBarFrame?.maxX == source.maxX)
    }
    
    @Test
    func menuStaysClearOfTheScreenEdges() {
        let source = CGRect(x: 230, y: 300, width: 168, height: 44)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: true, container: container,
                                       reactionBarSize: CGSize(width: 514, height: 56), detailsSize: CGSize(width: 250, height: 200))
        
        #expect(layout.reactionBarFrame == CGRect(x: 12, y: 236, width: 376, height: 56))
        #expect(layout.detailsFrame?.maxX == container.maxX - MessageMenuLayout.margin)
    }
    
    @Test
    func tallBubbleIsClippedToTheSpaceLeft() {
        let source = CGRect(x: 16, y: 0, width: 300, height: 2000)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: false, container: container,
                                       reactionBarSize: CGSize(width: 330, height: 56), detailsSize: CGSize(width: 250, height: 300))
        
        let spaceLeft: CGFloat = 760 - 56 - 8 - 300 - 8
        #expect(layout.bubbleFrame.minY == CGFloat(60 + 56 + 8))
        #expect(layout.bubbleFrame.height == spaceLeft)
    }
    
    @Test
    func landscapeKeepsTheBubbleVisibleAndScrollsTheCard() {
        let landscape = CGRect(x: 0, y: 8, width: 850, height: 356)
        let source = CGRect(x: 600, y: 250, width: 200, height: 44)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: true, container: landscape,
                                       reactionBarSize: CGSize(width: 330, height: 56), detailsSize: CGSize(width: 250, height: 342))
        
        let spaceLeft: CGFloat = 356 - 56 - 8 - 44 - 8
        #expect(layout.bubbleFrame.height == 44)
        #expect(layout.reactionBarFrame?.minY == landscape.minY)
        #expect(layout.detailsFrame?.height == spaceLeft)
        #expect(layout.detailsFrame?.maxY == landscape.maxY)
    }
    
    @Test
    func bubbleOutsideTheScreenIsPulledBackIn() {
        let source = CGRect(x: 500, y: 300, width: 200, height: 44)
        let layout = MessageMenuLayout(sourceFrame: source, alignsRight: true, container: container,
                                       reactionBarSize: nil, detailsSize: nil)
        
        #expect(layout.bubbleFrame == CGRect(x: 200, y: 300, width: 200, height: 44))
    }
    
    @Test
    func whoReactedListsTheCurrentUserFirstThenOldestFirst() {
        let reactions = [
            AggregatedReaction(accountOwnerID: "@me:gua", key: "❤️", senders: [sender("@rafa:gua", 3), sender("@me:gua", 5), sender("@camila:gua", 1)]),
            AggregatedReaction(accountOwnerID: "@me:gua", key: "😂", senders: [sender("@bia:gua", 2)])
        ]
        
        let rows = MessageReactionSummaryRow.rows(for: reactions)
        
        #expect(rows.map(\.id) == ["@me:gua", "@camila:gua", "@bia:gua", "@rafa:gua"])
        #expect(rows.map(\.isOwnUser) == [true, false, false, false])
    }
    
    @Test
    func whoReactedGroupsEachPersonsEmojiInMessageOrder() {
        let reactions = [
            AggregatedReaction(accountOwnerID: "@me:gua", key: "👍️", senders: [sender("@camila:gua", 4)]),
            AggregatedReaction(accountOwnerID: "@me:gua", key: "❤️", senders: [sender("@camila:gua", 1), sender("@rafa:gua", 1)])
        ]
        
        let rows = MessageReactionSummaryRow.rows(for: reactions)
        
        #expect(rows == [MessageReactionSummaryRow(id: "@camila:gua", isOwnUser: false, keys: ["👍️", "❤️"]),
                         MessageReactionSummaryRow(id: "@rafa:gua", isOwnUser: false, keys: ["❤️"])])
    }
    
    @Test
    func whoReactedShortensLongTextReactions() {
        let reactions = [AggregatedReaction(accountOwnerID: "@me:gua", key: "this is the best news I have heard all year", senders: [sender("@rafa:gua", 1)])]
        
        #expect(MessageReactionSummaryRow.rows(for: reactions).first?.keys == [reactions[0].displayKey])
        #expect(reactions[0].displayKey.count < reactions[0].key.count)
    }
    
    @Test
    func noReactionsMeansNobodyToList() {
        #expect(MessageReactionSummaryRow.rows(for: []) == [])
    }
    
    @Test
    func doubleTapShowsReactionsOverTheBubble() async throws {
        let item = makeTextItem(isOutgoing: false)
        let viewModel = makeViewModel(items: [item])
        let anchor = MessageMenuAnchor(frame: CGRect(x: 16, y: 300, width: 250, height: 80))
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.bindings.actionMenuInfo != nil }
        viewModel.context.send(viewAction: .displayTimelineItemMenu(itemID: item.id, presentation: .reactions(anchor)))
        try await deferred.fulfill()
        
        #expect(viewModel.context.actionMenuInfo?.id == item.id)
        #expect(viewModel.context.actionMenuInfo?.presentation == .reactions(anchor))
        #expect(viewModel.context.actionMenuInfo?.presentation.showsActions == false)
    }
    
    @Test
    func longPressShowsReactionsAndActions() async throws {
        let item = makeTextItem(isOutgoing: true)
        let viewModel = makeViewModel(items: [item])
        let anchor = MessageMenuAnchor(frame: CGRect(x: 120, y: 500, width: 250, height: 44))
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.bindings.actionMenuInfo != nil }
        viewModel.context.send(viewAction: .displayTimelineItemMenu(itemID: item.id, presentation: .reactionsAndActions(anchor)))
        try await deferred.fulfill()
        
        #expect(viewModel.context.actionMenuInfo?.presentation == .reactionsAndActions(anchor))
        #expect(viewModel.context.actionMenuInfo?.presentation.showsActions == true)
    }
    
    @Test
    func longPressOnARemovedMessageOpensNothing() async throws {
        let item = RedactedRoomTimelineItem(id: .randomEvent,
                                            body: "Message removed",
                                            timestamp: .mock,
                                            isOutgoing: false,
                                            isEditable: false,
                                            canBeRepliedTo: false,
                                            sender: .init(id: "@camila:gua"))
        let viewModel = makeViewModel(items: [item], isViewSourceEnabled: false)
        
        viewModel.context.send(viewAction: .displayTimelineItemMenu(itemID: item.id, presentation: .reactionsAndActions(MessageMenuAnchor(frame: .zero))))
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(viewModel.context.actionMenuInfo == nil)
    }
    
    @Test
    func accessibilityStillUsesTheSheet() async throws {
        let item = makeTextItem(isOutgoing: false)
        let viewModel = makeViewModel(items: [item])
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.bindings.actionMenuInfo != nil }
        viewModel.context.send(viewAction: .displayTimelineItemMenu(itemID: item.id))
        try await deferred.fulfill()
        
        #expect(viewModel.context.actionMenuInfo?.presentation == .sheet)
    }
    
    @Test
    func bubbleFrameIgnoresCopiesOutsideTheWindow() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let bubble = UIView(frame: CGRect(x: 16, y: 300, width: 250, height: 80))
        window.addSubview(bubble)
        let earlierCopy = UIView(frame: bubble.bounds)
        let accessibilityCopy = UIView(frame: bubble.bounds)
        let reader = WindowFrameReader()
        
        reader.track(earlierCopy)
        reader.track(bubble)
        reader.track(accessibilityCopy)
        
        #expect(reader.frame == CGRect(x: 16, y: 300, width: 250, height: 80))
    }
    
    @Test
    func gesturesAnchorTheMenusToTheBubbleOnScreen() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let bubble = UIView(frame: CGRect(x: 120, y: 500, width: 250, height: 44))
        window.addSubview(bubble)
        let accessibilityCopy = UIView(frame: bubble.bounds)
        let reader = WindowFrameReader()
        reader.track(bubble)
        reader.track(accessibilityCopy)
        
        let doubleTap = TimelineItemMenuPresentation.floating(showsActions: false, over: reader)
        let longPress = TimelineItemMenuPresentation.floating(showsActions: true, over: reader)
        
        #expect(doubleTap.anchor?.frame == CGRect(x: 120, y: 500, width: 250, height: 44))
        #expect(!doubleTap.showsActions)
        #expect(longPress.anchor?.frame == CGRect(x: 120, y: 500, width: 250, height: 44))
        #expect(longPress.showsActions)
        
        bubble.frame.origin.y = 320
        
        #expect(doubleTap.anchor?.frame == CGRect(x: 120, y: 320, width: 250, height: 44))
    }
    
    @Test
    func gesturesOpenTheSheetWhenTheBubbleIsOffScreen() {
        let detachedBubble = UIView(frame: CGRect(x: 16, y: 300, width: 250, height: 80))
        let reader = WindowFrameReader()
        reader.track(detachedBubble)
        
        #expect(reader.frame == nil)
        #expect(TimelineItemMenuPresentation.floating(showsActions: false, over: reader) == .sheet)
        #expect(TimelineItemMenuPresentation.floating(showsActions: true, over: reader) == .sheet)
    }
    
    @Test
    func selectShowsTheMessageText() async throws {
        let item = makeTextItem(isOutgoing: false, body: "Que paz nesse lugar 😍")
        let viewModel = makeViewModel(items: [item])
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.bindings.textSelectionInfo != nil }
        viewModel.context.send(viewAction: .handleTimelineItemMenuAction(itemID: item.id, action: .select))
        try await deferred.fulfill()
        
        #expect(viewModel.context.textSelectionInfo == TimelineItemTextSelectionInfo(id: item.id, text: "Que paz nesse lugar 😍"))
    }
    
    @Test
    func selectWritesMentionsOutLikeTheirPills() async throws {
        let formattedBody = AttributedStringBuilder(mentionBuilder: MentionBuilder())
            .fromHTML("Oi <a href=\"https://matrix.to/#/@camila:gua.global\">Camila</a>, tudo bem?")
        let item = TextRoomTimelineItem(id: .randomEvent,
                                        timestamp: .mock,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: .init(id: "@rafa:gua"),
                                        content: .init(body: "Oi [Camila](https://matrix.to/#/@camila:gua.global), tudo bem?", formattedBody: formattedBody))
        let viewModel = makeViewModel(items: [item])
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.bindings.textSelectionInfo != nil }
        viewModel.context.send(viewAction: .handleTimelineItemMenuAction(itemID: item.id, action: .select))
        try await deferred.fulfill()
        
        #expect(viewModel.context.textSelectionInfo?.text == "Oi @camila, tudo bem?")
    }
    
    @Test
    func selectionTextKeepsPlainBodiesAsTheyAre() {
        #expect(MessageSelectionText.make(body: "**not markdown here**", formattedBody: nil) { _ in "" } == "**not markdown here**")
    }
    
    @Test(arguments: LiftedMedia.allCases)
    func theLiftedBubbleKeepsSomeoneElsesMediaHidden(media: LiftedMedia) async throws {
        let item = try media.makeItem(isOutgoing: false)
        let hidden = try hostLiftedBubble(for: item, timelineMediaVisibility: .never)
        defer { hidden.window.isHidden = true }
        let shown = try hostLiftedBubble(for: item, timelineMediaVisibility: .always)
        defer { shown.window.isHidden = true }
        
        try await waitUntil(shown.window) { shown.requestedURLs.contains(media.url) }
        // The hidden copy was shown first, so by now it would have asked for its media if it ignored the setting.
        #expect(hidden.requestedURLs.isEmpty)
    }
    
    @Test
    func theLiftedBubbleShowsYourOwnMediaButNotTheQuotedPhoto() async throws {
        let item = try LiftedMedia.photoReplyingToPhoto.makeItem(isOutgoing: true)
        let lifted = try hostLiftedBubble(for: item, timelineMediaVisibility: .never)
        defer { lifted.window.isHidden = true }
        
        try await waitUntil(lifted.window) { lifted.requestedURLs.contains(LiftedMedia.photoReplyingToPhoto.url) }
        #expect(!lifted.requestedURLs.contains(LiftedMedia.quotedPhotoURL))
    }
    
    private func hostLiftedBubble(for item: EventBasedTimelineItemProtocol, timelineMediaVisibility: TimelineMediaVisibility) throws -> LiftedBubble {
        let viewModel = TimelineViewModel.mock(timelineMediaVisibility: timelineMediaVisibility)
        let mediaProvider = try #require(viewModel.context.mediaProvider as? MediaProviderMock)
        // With nothing in the cache, media shows only by being requested.
        mediaProvider.imageFromSourceSizeClosure = { _, _ in nil }
        let actions = try #require(makeActions(for: item))
        let overlay = MessageMenuOverlay(item: item,
                                         actions: actions,
                                         presentation: .reactionsAndActions(MessageMenuAnchor(frame: CGRect(x: 16, y: 120, width: 300, height: 340))),
                                         groupStyle: .single,
                                         animatesIn: false) { }
            .environmentObject(viewModel.context)
            .environment(\.timelineContext, viewModel.context)
        
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: overlay)
        window.isHidden = false
        window.layoutIfNeeded()
        return LiftedBubble(window: window, viewModel: viewModel, mediaProvider: mediaProvider)
    }
    
    private func waitUntil(_ window: UIWindow, _ condition: () -> Bool) async throws {
        var attempts = 0
        while !condition(), attempts < 100 {
            attempts += 1
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
        }
        #expect(condition())
    }
    
    enum LiftedMedia: CaseIterable {
        case photoReplyingToPhoto
        case sticker
        case gif
        
        static let quotedPhotoURL: URL = "mxc://gua.test/quoted"
        
        var url: URL {
            switch self {
            case .photoReplyingToPhoto: "mxc://gua.test/photo"
            case .sticker: "mxc://gua.test/sticker"
            case .gif: "mxc://gua.test/gif"
            }
        }
        
        func makeItem(isOutgoing: Bool) throws -> EventBasedTimelineItemProtocol {
            let sender = TimelineItemSender(id: isOutgoing ? "@me:gua" : "@camila:gua")
            switch self {
            case .photoReplyingToPhoto:
                let quoted = try ImageInfoProxy(source: MediaSourceProxy(url: Self.quotedPhotoURL, mimeType: "image/jpeg"), width: 800, height: 600, mimeType: "image/jpeg", fileSize: 1)
                return try ImageRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: isOutgoing, isEditable: false, canBeRepliedTo: true, sender: sender,
                                                 content: .init(filename: "photo.jpg", imageInfo: imageInfo(mimeType: "image/jpeg"), thumbnailInfo: nil,
                                                                blurhash: "L%KUc%kqS$RP?Ks,WEf8OlrqaekW", contentType: .jpeg),
                                                 properties: .init(replyDetails: .loaded(sender: .init(id: "@rafa:gua"), eventID: "$quoted",
                                                                                         eventContent: .message(.image(.init(filename: "quoted.jpg", imageInfo: quoted, thumbnailInfo: nil))))))
            case .sticker:
                return try StickerRoomTimelineItem(id: .randomEvent, body: "Cat", timestamp: .mock, isOutgoing: isOutgoing, isEditable: false, canBeRepliedTo: true,
                                                   sender: sender, imageInfo: imageInfo(mimeType: "image/png"))
            case .gif:
                return try ImageRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: isOutgoing, isEditable: false, canBeRepliedTo: true, sender: sender,
                                                 content: .init(filename: "cat.gif", imageInfo: imageInfo(mimeType: "image/gif", isAnimated: true), thumbnailInfo: nil, contentType: .gif))
            }
        }
        
        private func imageInfo(mimeType: String, isAnimated: Bool = false) throws -> ImageInfoProxy {
            try ImageInfoProxy(source: MediaSourceProxy(url: url, mimeType: mimeType), width: 160, height: 160, mimeType: mimeType, fileSize: 1, isAnimated: isAnimated)
        }
    }
    
    private func sender(_ id: String, _ minute: Double) -> ReactionSender {
        ReactionSender(id: id, timestamp: Date(timeIntervalSince1970: minute * 60))
    }
    
    private func makeTextItem(isOutgoing: Bool, body: String = "Me mudei pra Floripa ano passado") -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: .randomEvent,
                             timestamp: .mock,
                             isOutgoing: isOutgoing,
                             isEditable: isOutgoing,
                             canBeRepliedTo: true,
                             sender: .init(id: isOutgoing ? "@me:gua" : "@camila:gua"),
                             content: .init(body: body))
    }
    
    private func makeActions(for item: EventBasedTimelineItemProtocol,
                             timelineKind: TimelineKind = .live,
                             isViewSourceEnabled: Bool = false,
                             areThreadsEnabled: Bool = false,
                             emojiProvider: EmojiProviderProtocol = EmojiProviderStub(frequentlyUsed: [])) -> TimelineItemMenuActions? {
        TimelineItemMenuActionProvider(timelineItem: item,
                                       canCurrentUserSendMessage: true,
                                       canCurrentUserRedactSelf: true,
                                       canCurrentUserRedactOthers: false,
                                       canCurrentUserPin: true,
                                       pinnedEventIDs: [],
                                       isViewSourceEnabled: isViewSourceEnabled,
                                       areThreadsEnabled: areThreadsEnabled,
                                       timelineKind: timelineKind,
                                       emojiProvider: emojiProvider)
            .makeActions()
    }
    
    private func makeViewModel(items: [RoomTimelineItemProtocol], isViewSourceEnabled: Bool? = nil) -> TimelineViewModel {
        let userSettings = UserSettings.mock()
        if let isViewSourceEnabled {
            userSettings.app.viewSourceEnabled = isViewSourceEnabled
        }
        
        return TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(name: "")),
                                 timelineController: TimelineControllerMock(.init(timelineItems: items)),
                                 userSession: UserSessionMock(.init(userSettings: userSettings)),
                                 mediaPlayerProvider: MediaPlayerProviderMock(),
                                 userIndicatorController: UserIndicatorControllerMock(),
                                 appMediator: AppMediatorMock(.init()),
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 emojiProvider: EmojiProvider(userSettings: userSettings),
                                 linkMetadataProvider: LinkMetadataProvider(),
                                 timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
}

private struct LiftedBubble {
    let window: UIWindow
    let viewModel: TimelineViewModel
    let mediaProvider: MediaProviderMock
    
    var requestedURLs: Set<URL> {
        Set(mediaProvider.loadImageRetryingOnReconnectionSizeReceivedInvocations.map(\.source.url) + mediaProvider.loadImageDataFromSourceReceivedInvocations.map(\.url))
    }
}

private struct EmojiProviderStub: EmojiProviderProtocol {
    let frequentlyUsed: [String]
    
    var state: EmojiProviderState {
        .notLoaded
    }
    
    func categories(searchString: String?) async -> [EmojiCategory] {
        []
    }
    
    func frequentlyUsedSystemEmojis() -> [String] {
        frequentlyUsed
    }
    
    func markEmojiAsFrequentlyUsed(_ emoji: String) { }
}
