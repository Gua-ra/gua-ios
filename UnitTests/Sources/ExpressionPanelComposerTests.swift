//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI
import Testing
import WysiwygComposer

/// The panel's sends leave the composer's text as typed and only drop a reply they answered.
@MainActor
final class ExpressionPanelComposerTests {
    private let directory: URL
    private var composer: ComposerToolbarViewModel!
    private var panel: ExpressionPanelViewModel!
    private var stickerSender: StickerSenderMock!
    private var gifSender: GifSenderMock!
    private var sentStickers = 0
    private var cancellables = Set<AnyCancellable>()
    
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "ExpressionPanelComposerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appending(path: "data"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appending(path: "cache"), withIntermediateDirectories: true)
        
        composer = ComposerToolbarViewModel(roomProxy: JoinedRoomProxyMock(.init()),
                                            wysiwygViewModel: WysiwygComposerViewModel(),
                                            completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                            mediaProvider: MediaProviderMock(.init()),
                                            mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                            userSettings: UserSettings.mock(),
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            composerDraftService: ComposerDraftServiceMock(.init()))
        composer.context.composerFormattingEnabled = false
        
        let roomProxy = JoinedRoomProxyMock(.init())
        roomProxy.loadOrFetchEventDetailsForReturnValue = .success(TimelineEventSDKMock())
        stickerSender = StickerSenderMock()
        stickerSender.sendRelationReturnValue = .success("$sticker")
        gifSender = GifSenderMock()
        gifSender.sendCaptionInReplyToEventIDReturnValue = .success(())
        let gifProvider = GifProviderMock()
        gifProvider.underlyingId = KlipyGifProvider.providerID
        gifProvider.underlyingIsAvailable = true
        let packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        let appSettings = AppSettings.volatile()
        appSettings.guaGifSearchEnabled = true
        
        panel = ExpressionPanelViewModel(stickersAndGifs: StickersAndGifs(clientProxy: ClientProxyMock(.init()),
                                                                          appSettings: appSettings,
                                                                          sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"),
                                                                                                                 cacheDirectory: directory.appending(path: "cache")),
                                                                          gifProvider: gifProvider,
                                                                          packClient: packClient),
                                         roomProxy: roomProxy,
                                         stickerSender: stickerSender,
                                         gifSender: gifSender,
                                         cutoutService: StickerCutoutServiceMock(),
                                         appSettings: appSettings,
                                         threadRootEventID: nil,
                                         latestEventID: { nil },
                                         loadedReplyTarget: { _ in .notLoaded },
                                         mediaProvider: MediaProviderMock(.init()),
                                         userIndicatorController: UserIndicatorControllerMock())
        
        // The same wiring as the room and thread coordinators.
        composer.actions
            .sink { [weak self] in self?.panel.process(composerAction: $0) }
            .store(in: &cancellables)
        panel.actions
            .sink { [weak self] action in
                switch action {
                case .didSendReply:
                    self?.composer.process(timelineAction: .setMode(mode: .default))
                case .didSendSticker:
                    self?.sentStickers += 1
                }
            }
            .store(in: &cancellables)
    }
    
    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
    
    @Test
    func typedTextSurvivesAGifAndTheReplyIsDropped() async throws {
        typeAndReply()
        
        panel.context.send(viewAction: .openGif(gif))
        panel.context.send(viewAction: .sendGif)
        try await waitUntil { self.composer.state.composerMode == .default }
        
        #expect(gifSender.sendCaptionInReplyToEventIDReceivedArguments?.inReplyToEventID == "$reply")
        #expect(composer.context.plainComposerText.string == "Hello")
    }
    
    @Test
    func typedTextSurvivesAStickerAndTheReplyIsDropped() async throws {
        typeAndReply()
        
        panel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker, shortcode: nil, isFavourite: false)))
        try await waitUntil { self.composer.state.composerMode == .default }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .reply(eventID: "$reply"))
        #expect(composer.context.plainComposerText.string == "Hello")
    }
    
    @Test
    func aReplyPickedWhileAStickerIsSentStaysOpen() async throws {
        typeAndReply()
        let otherReply = ComposerMode.reply(eventID: "$other", replyDetails: .loading(eventID: "$other"), isThread: false)
        stickerSender.sendRelationClosure = { [weak self] _, _ in
            self?.composer.process(timelineAction: .setMode(mode: otherReply))
            return .success("$sticker")
        }
        
        panel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker, shortcode: nil, isFavourite: false)))
        try await waitUntil { self.sentStickers == 1 }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .reply(eventID: "$reply"))
        #expect(composer.state.composerMode == otherReply)
    }
    
    @Test
    func aStickerSentFromAChatMovesItToTheNewestMessage() async throws {
        let timelineController = TimelineControllerMock(.init())
        let coordinator = RoomScreenCoordinator(parameters: .init(userSession: stickersUserSession,
                                                                  roomProxy: roomProxyThatSends,
                                                                  timelineController: timelineController,
                                                                  mediaPlayerProvider: MediaPlayerProviderMock(),
                                                                  emojiProvider: EmojiProvider(userSettings: .mock()),
                                                                  linkMetadataProvider: LinkMetadataProvider(),
                                                                  completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                                  ongoingCallRoomIDPublisher: .init(.init(nil)),
                                                                  appMediator: AppMediatorMock(.init()),
                                                                  analytics: AnalyticsServiceMock(.init()),
                                                                  composerDraftService: ComposerDraftServiceMock(.init()),
                                                                  timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                                  userIndicatorController: UserIndicatorControllerMock()))
        coordinator.start()
        
        try await sendStickerWhileReadingOlderMessages(from: coordinator.expressionPanelViewModel, in: timelineController)
        
        try await waitUntil { timelineController.focusLiveCalled }
        coordinator.stop()
    }
    
    @Test
    func aStickerSentFromAThreadMovesItToTheNewestMessage() async throws {
        let timelineController = TimelineControllerMock(.init(timelineKind: .thread(rootEventID: "$root")))
        let coordinator = ThreadTimelineScreenCoordinator(parameters: .init(userSession: stickersUserSession,
                                                                            roomProxy: roomProxyThatSends,
                                                                            focussedEventID: nil,
                                                                            timelineController: timelineController,
                                                                            mediaPlayerProvider: MediaPlayerProviderMock(),
                                                                            emojiProvider: EmojiProvider(userSettings: .mock()),
                                                                            linkMetadataProvider: LinkMetadataProvider(),
                                                                            completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                                            appMediator: AppMediatorMock(.init()),
                                                                            analytics: AnalyticsServiceMock(.init()),
                                                                            composerDraftService: ComposerDraftServiceMock(.init()),
                                                                            timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                                            userIndicatorController: UserIndicatorControllerMock()))
        coordinator.start()
        
        try await sendStickerWhileReadingOlderMessages(from: coordinator.expressionPanelViewModel, in: timelineController)
        
        try await waitUntil { timelineController.focusLiveCalled }
        coordinator.stop()
    }
    
    @Test
    func theTextFieldTakesGlyphsOnlyWhileTheChatIsUnencrypted() async throws {
        let roomInfoSubject = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(.init(isEncrypted: false)))
        let roomProxy = JoinedRoomProxyMock(.init())
        roomProxy.infoPublisher = roomInfoSubject.asCurrentValuePublisher()
        let composer = ComposerToolbarViewModel(roomProxy: roomProxy,
                                                wysiwygViewModel: WysiwygComposerViewModel(),
                                                completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                mediaProvider: MediaProviderMock(.init()),
                                                mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                                userSettings: stickersUserSession.userSettings,
                                                analyticsService: AnalyticsServiceMock(.init()),
                                                composerDraftService: ComposerDraftServiceMock(.init()))
        composer.context.composerFormattingEnabled = false
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ComposerToolbar(context: composer.context, expressionPanel: panel.context))
        window.isHidden = false
        defer { window.isHidden = true }
        
        try await waitUntil { self.textFieldTakesGlyphs(in: window) == true }
        roomInfoSubject.send(RoomInfoProxyMock(.init(isEncrypted: true)))
        try await waitUntil { self.textFieldTakesGlyphs(in: window) == false }
    }
    
    @Test
    func sendsWithoutAReplyLeaveTheComposerUntouched() async throws {
        composer.process(timelineAction: .setText(plainText: "Hello", htmlText: nil))
        let edit = ComposerMode.edit(originalEventOrTransactionID: .eventID("$edit"), type: .default)
        composer.process(timelineAction: .setMode(mode: edit))
        
        panel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker, shortcode: nil, isFavourite: false)))
        panel.context.send(viewAction: .openGif(gif))
        panel.context.send(viewAction: .sendGif)
        try await waitUntil { self.stickerSender.sendRelationCalled && self.panel.state.bindings.gifPreview == nil }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == nil)
        #expect(composer.state.composerMode == edit)
        #expect(composer.context.plainComposerText.string == "Hello")
    }
    
    @Test
    func panelGIFsSkipTheCallbackThatClearsTheComposer() async {
        let timelineProxy = TimelineProxyMock(.init(timelineItemProvider: makeItemProvider()))
        var sentReplyEventIDs: [String?] = []
        timelineProxy.sendImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDRequestHandleClosure = { _, _, _, _, inReplyToEventID, _ in
            sentReplyEventIDs.append(inReplyToEventID)
            return .success(())
        }
        let controller = TimelineController(roomProxy: JoinedRoomProxyMock(.init()),
                                            timelineProxy: timelineProxy,
                                            initialFocussedEventID: nil,
                                            timelineItemFactory: RoomTimelineItemFactory(userID: "@alice:matrix.org",
                                                                                         attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()),
                                                                                         stateEventStringBuilder: RoomStateEventStringBuilder(userID: "@alice:matrix.org")),
                                            mediaProvider: MediaProviderMock(.init()),
                                            userSettings: .mock())
        var sentCallbacks = 0
        controller.callbacks
            .sink {
                if case .messageSentOrEdited = $0 {
                    sentCallbacks += 1
                }
            }
            .store(in: &cancellables)
        let info = ImageInfo(height: 1, width: 1, mimetype: "image/webp", size: 1, thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: true)
        
        _ = await controller.sendAnimatedImage(url: .homeDirectory, thumbnailURL: .homeDirectory, imageInfo: info, caption: nil, inReplyToEventID: "$reply")
        #expect(sentReplyEventIDs == ["$reply"])
        #expect(sentCallbacks == 0)
        
        _ = await controller.sendImage(url: .homeDirectory, thumbnailURL: .homeDirectory, imageInfo: info, caption: nil, inReplyToEventID: nil) { _ in }
        #expect(sentCallbacks == 1)
    }
    
    private var sticker: StickerImage {
        StickerImage(url: "mxc://gua.global/cat", body: "Cat", info: nil)
    }
    
    private var gif: GifItem {
        let file = GifFile(url: .homeDirectory, width: 200, height: 100, size: 1000)
        return GifItem(id: "hello", title: "Hello", renditions: [.sm: GifRendition(name: .sm, animated: file, still: file)])
    }
    
    private var stickersUserSession: UserSessionMock {
        let appSettings = AppSettings.volatile()
        appSettings.guaStickersAndGifsEnabled = true
        return UserSessionMock(.init(userSettings: appSettings.userSettings(for: "@alice:matrix.org")))
    }
    
    private var roomProxyThatSends: JoinedRoomProxyMock {
        let roomProxy = JoinedRoomProxyMock(.init())
        roomProxy.sendRawEventTypeContentReturnValue = .success("$sticker")
        return roomProxy
    }
    
    /// A timeline that isn't live shows older messages, and its controller is asked for the newest ones when the chat moves down.
    private func sendStickerWhileReadingOlderMessages(from panel: ExpressionPanelViewModel?, in timelineController: TimelineControllerMock) async throws {
        timelineController.callbacks.send(.isLive(false))
        try await Task.sleep(for: .milliseconds(50))
        try #require(panel).context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker, shortcode: nil, isFavourite: false)))
    }
    
    /// The composer's text view is private to its file, and UIKit's own getter depends on the pasteboard.
    private func textFieldTakesGlyphs(in view: UIView) -> Bool? {
        view.layoutIfNeeded()
        let ownValue = view is UITextView ? Mirror(reflecting: view).children.first { $0.label == "acceptsStickerGlyphs" }?.value as? Bool : nil
        return ownValue ?? view.subviews.lazy.compactMap { self.textFieldTakesGlyphs(in: $0) }.first
    }
    
    private func typeAndReply() {
        composer.process(timelineAction: .setText(plainText: "Hello", htmlText: nil))
        composer.process(timelineAction: .setMode(mode: .reply(eventID: "$reply", replyDetails: .loading(eventID: "$reply"), isThread: false)))
    }
    
    private func makeItemProvider() -> TimelineItemProviderMock {
        let paginationState = TimelinePaginationState(backward: .idle, forward: .endReached)
        let provider = TimelineItemProviderMock()
        provider.kind = .live
        provider.itemProxies = []
        provider.paginationState = paginationState
        provider.membershipChangePublisher = PassthroughSubject().eraseToAnyPublisher()
        provider.updatePublisher = CurrentValueSubject<([TimelineItemProxy], TimelinePaginationState), Never>(([], paginationState)).eraseToAnyPublisher()
        return provider
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
