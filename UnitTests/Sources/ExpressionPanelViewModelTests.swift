//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import ImageIO
import MatrixRustSDKMocks
import SwiftUI
import Testing

@MainActor
final class ExpressionPanelViewModelTests {
    private let info = StickerImageInfo(width: 256, height: 256, mimetype: "image/png", size: 1000)
    
    private let directory: URL
    private var appSettings: AppSettings!
    private var clientProxy: ClientProxyMock!
    private var gifProvider: GifProviderMock!
    private var packClient: StickerPackClientMock!
    private var stickerSender: StickerSenderMock!
    private var gifSender: GifSenderMock!
    private var roomProxy: JoinedRoomProxyMock!
    private var stickersAndGifs: StickersAndGifs!
    private let userIndicatorController = UserIndicatorControllerMock()
    private var viewModel: ExpressionPanelViewModel!
    /// The timeline has gone to its newest messages and no longer holds the events it was opened with.
    private var hasTimelineMoved = false
    private var actions: [ExpressionPanelViewModelAction] = []
    private var cancellables = Set<AnyCancellable>()
    
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "ExpressionPanelViewModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appending(path: "data"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appending(path: "cache"), withIntermediateDirectories: true)
        appSettings = AppSettings.volatile()
        appSettings.guaGifSearchEnabled = true
        clientProxy = ClientProxyMock(.init())
        
        gifProvider = GifProviderMock()
        gifProvider.underlyingId = KlipyGifProvider.providerID
        gifProvider.underlyingIsAvailable = true
        gifProvider.trendingPageReturnValue = .success(GifPage(items: [gif("trending")], page: 1, hasNext: false))
        gifProvider.searchPageClosure = { [weak self] query, page in
            .success(GifPage(items: [self?.gif(query) ?? .init(id: query, title: query, renditions: [:])], page: page, hasNext: false))
        }
        
        packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        stickerSender = StickerSenderMock()
        stickerSender.sendRelationReturnValue = .success("$sticker")
        gifSender = GifSenderMock()
        gifSender.sendCaptionInReplyToEventIDReturnValue = .success(())
    }
    
    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
    
    @Test
    func firstOpenShowsStickersAndTheLastTabIsRemembered() {
        makeViewModel()
        #expect(viewModel.state.tab == .stickers)
        
        viewModel.context.send(viewAction: .selectTab(.gifs))
        makeViewModel()
        
        #expect(viewModel.state.tab == .gifs)
    }
    
    @Test
    func sectionsAreRecentFavouritesMineThenChatPacks() async throws {
        var library = StickerLibrary(contentJSON: nil)
        try library.add(sticker("mine"), now: 1)
        try Data(library.contentJSON.utf8).write(to: directory.appending(path: "cache/account-data-global.gua.stickers.json"))
        packClient.packEventsRoomIDReturnValue = .success([StickerPackStateEvent(eventType: StickerPack.stableEventType,
                                                                                 stateKey: "cats",
                                                                                 content: .object(["images": .object(["wave": sticker("wave").json])]))])
        makeViewModel()
        
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent, .mine])
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.stickerSections.count == 3 }
        viewModel.context.send(viewAction: .favouriteSticker(sticker("mine")))
        try await waitUntil { self.viewModel.state.stickerSections.count == 4 }
        
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent, .favourites, .mine, .pack("m.room.image_pack|cats")])
        #expect(viewModel.state.stickerSections.last?.title == "Family")
    }
    
    @Test
    func chatPacksThatFailedToLoadAreAskedForWhenThePanelOpensAgain() async throws {
        packClient.packEventsRoomIDReturnValue = .failure(.missingAccessToken)
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.packClient.packEventsRoomIDCallsCount == 1 }
        viewModel.context.send(viewAction: .setPresentation(.hidden))
        
        packClient.packEventsRoomIDReturnValue = .success([StickerPackStateEvent(eventType: StickerPack.stableEventType,
                                                                                 stateKey: "cats",
                                                                                 content: .object(["images": .object(["wave": sticker("wave").json])]))])
        // The failure can still be on its way back to the view model.
        try await waitUntil {
            self.viewModel.context.send(viewAction: .setPresentation(.hidden))
            self.viewModel.context.send(viewAction: .setPresentation(.compact))
            return self.viewModel.state.stickerSections.contains { $0.id == .pack("m.room.image_pack|cats") }
        }
        
        viewModel.context.send(viewAction: .setPresentation(.hidden))
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await Task.sleep(for: .milliseconds(50))
        #expect(packClient.packEventsRoomIDCallsCount == 2)
    }
    
    @Test
    func aPhotoThatCannotBeReadIsTold() {
        makeViewModel()
        
        viewModel.context.send(viewAction: .pickedPhoto(nil))
        
        #expect(viewModel.state.bindings.stickerEditor == nil)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.screenMediaPickerErrorFailedSelection)
    }
    
    @Test
    func stickerSearchMatchesBodiesAndShortcodesWithoutCaseOrAccents() {
        #expect(ExpressionPanelViewModel.matches("ELEFANTE", image: StickerImage(url: "mxc://a/b", body: "Elefante dançando", info: nil), shortcode: nil))
        #expect(ExpressionPanelViewModel.matches("dancando", image: StickerImage(url: "mxc://a/b", body: "Elefante dançando", info: nil), shortcode: nil))
        #expect(ExpressionPanelViewModel.matches("wav", image: StickerImage(url: "mxc://a/b", body: nil, info: nil), shortcode: "wave"))
        #expect(!ExpressionPanelViewModel.matches("cat", image: StickerImage(url: "mxc://a/b", body: "Dog", info: nil), shortcode: "dog"))
    }
    
    @Test
    func searchFiltersEverySection() throws {
        let recents = [sticker("cat", body: "Gato"), sticker("dog", body: "Cão")]
        try JSONEncoder().encode(recents).write(to: directory.appending(path: "data/gua-recent-stickers.json"))
        makeViewModel()
        
        viewModel.context.send(viewAction: .updateSearch("cao"))
        
        #expect(viewModel.state.stickerSections.first?.items.map(\.image.url) == ["mxc://gua.global/dog"])
        #expect(!gifProvider.searchPageCalled)
    }
    
    @Test
    func aSearchShowsOnlyWhatItFinds() throws {
        try storeStickers(recent: [sticker("cat", body: "Gato")], mine: [sticker("dog", body: "Cão")])
        makeViewModel()
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent, .mine])
        #expect(viewModel.state.showsCreateSticker)
        
        viewModel.context.send(viewAction: .updateSearch("gato"))
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent])
        #expect(!viewModel.state.showsCreateSticker)
        #expect(!viewModel.state.hasNoStickerResults)
        
        viewModel.context.send(viewAction: .updateSearch("cao"))
        #expect(viewModel.state.stickerSections.map(\.id) == [.mine])
        #expect(!viewModel.state.showsCreateSticker)
        #expect(!viewModel.state.hasNoStickerResults)
        
        viewModel.context.send(viewAction: .updateSearch("bird"))
        #expect(viewModel.state.stickerSections.isEmpty)
        #expect(!viewModel.state.showsCreateSticker)
        #expect(viewModel.state.hasNoStickerResults)
        
        viewModel.context.send(viewAction: .updateSearch(""))
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent, .mine])
        #expect(viewModel.state.showsCreateSticker)
        #expect(!viewModel.state.hasNoStickerResults)
    }
    
    @Test
    func aSearchOfSpacesKeepsRecentForItsCreateStickerTile() throws {
        try storeStickers(mine: [sticker("dog", body: "Cão")])
        makeViewModel()
        
        viewModel.context.send(viewAction: .updateSearch("bird"))
        viewModel.context.send(viewAction: .updateSearch(" \n "))
        
        #expect(viewModel.state.stickerSections.map(\.id) == [.recent, .mine])
        #expect(viewModel.state.stickerSections.first?.items.isEmpty == true)
        #expect(viewModel.state.showsCreateSticker)
        #expect(!viewModel.state.hasNoStickerResults)
    }
    
    @Test
    func gifSearchWaitsForTypingToStop() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        makeViewModel(searchDebounce: .milliseconds(100))
        
        for text in ["h", "ha", "hap", "happy"] {
            viewModel.context.send(viewAction: .updateSearch(text))
        }
        try await waitUntil { self.gifProvider.searchPageCalled }
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(gifProvider.searchPageCallsCount == 1)
        #expect(gifProvider.searchPageReceivedArguments?.query == "happy")
        #expect(viewModel.state.gifItems.map(\.id) == ["happy"])
    }
    
    @Test
    func aNewSearchCancelsTheOneRunning() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProvider.searchPageClosure = { [weak self] query, page in
            if query == "slow" {
                try? await Task.sleep(for: .milliseconds(300))
            }
            return .success(GifPage(items: [self?.gif(query) ?? .init(id: query, title: query, renditions: [:])], page: page, hasNext: false))
        }
        makeViewModel(searchDebounce: .milliseconds(10))
        
        viewModel.context.send(viewAction: .updateSearch("slow"))
        try await waitUntil { self.gifProvider.searchPageCallsCount == 1 }
        viewModel.context.send(viewAction: .updateSearch("fast"))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["fast"] }
        try await Task.sleep(for: .milliseconds(400))
        
        #expect(viewModel.state.gifItems.map(\.id) == ["fast"])
    }
    
    @Test
    func gifsPageInTheProviderOrder() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProvider.trendingPageClosure = { [weak self] page in
            guard let self else { return .failure(.cancelled) }
            return page == 1
                ? .success(GifPage(items: [gif("b"), gif("a")], page: 1, hasNext: true))
                : .success(GifPage(items: [gif("d"), gif("c")], page: 2, hasNext: false))
        }
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        viewModel.context.send(viewAction: .loadMoreGifs)
        try await waitUntil { self.viewModel.state.gifItems.count == 4 }
        
        #expect(viewModel.state.gifItems.map(\.id) == ["b", "a", "d", "c"])
        #expect(!viewModel.state.gifHasNextPage)
        #expect(gifProvider.trendingPageReceivedInvocations == [1, 2])
    }
    
    @Test
    func withoutAKeyGifsAreUnavailable() {
        gifProvider.underlyingIsAvailable = false
        appSettings.guaExpressionPanelShowsGifs = true
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .updateSearch("hi"))
        
        #expect(viewModel.state.gifContent == .unavailable)
        #expect(!gifProvider.trendingPageCalled)
    }
    
    @Test
    func failedGifsCanBeRetried() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProvider.trendingPageReturnValue = .failure(.server(status: 500))
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .failed }
        
        gifProvider.trendingPageReturnValue = .success(GifPage(items: [gif("ok")], page: 1, hasNext: false))
        viewModel.context.send(viewAction: .retryGifs)
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        
        #expect(viewModel.state.gifItems.map(\.id) == ["ok"])
    }
    
    @Test
    func recentGifsKeepThisDevicesOrder() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        try JSONEncoder().encode(["second", "first"]).write(to: directory.appending(path: "data/gua-recent-gifs.json"))
        gifProvider.itemsIdsReturnValue = .success([gif("first"), gif("second")])
        makeViewModel()
        
        viewModel.context.send(viewAction: .selectGifSource(.recent))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        
        #expect(viewModel.state.gifItems.map(\.id) == ["second", "first"])
    }
    
    @Test
    func sentStickerAnswersTheReplyAndJoinsRecents() async throws {
        makeViewModel()
        viewModel.process(composerAction: .composerModeChanged(mode: .reply(eventID: "$reply", replyDetails: .loading(eventID: "$reply"), isThread: false)))
        let item = StickerPanelItem(section: .mine, image: sticker("cat").with(added: 4), shortcode: "s4", isFavourite: false)
        
        viewModel.context.send(viewAction: .sendSticker(item))
        try await waitUntil { self.actions.contains(.didSendReply) }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .reply(eventID: "$reply"))
        #expect(stickerSender.sendRelationReceivedArguments?.image == sticker("cat"))
        #expect(stickersAndGifs.recentStickers.itemsPublisher.value == [sticker("cat")])
        #expect(viewModel.state.sendingStickerIDs.isEmpty)
    }
    
    @Test
    func stickersInAThreadFallBackToItsLatestEvent() async throws {
        makeViewModel(threadRootEventID: "$root")
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .thread(rootEventID: "$root", latestEventID: "$latest"))
    }
    
    @Test
    func aStickerReplyInAThreadAnswersTheChosenMessage() async throws {
        makeViewModel(threadRootEventID: "$root")
        replyTo("$chosen", isThread: true)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .threadReply(rootEventID: "$root", eventID: "$chosen"))
    }
    
    @Test
    func aStickerReplyFromTheChatToAThreadedMessageStaysInItsThread() async throws {
        makeViewModel(loadedEvents: ["$chosen": "$root"])
        replyTo("$chosen", isThread: true)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.actions.contains(.didSendReply) }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .thread(rootEventID: "$root", latestEventID: "$chosen"))
        #expect(actions == [.didStartSendingSticker, .didSendReply])
    }
    
    @Test
    func aReplyToTheThreadRootFromTheChatStaysInTheChat() async throws {
        makeViewModel(loadedEvents: ["$chosen": "$root"])
        
        replyTo("$chosen", isThread: true)
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCallsCount == 1 }
        replyTo("$root", isThread: false)
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("dog"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCallsCount == 2 }
        
        #expect(stickerSender.sendRelationReceivedInvocations.map(\.relation) == [.thread(rootEventID: "$root", latestEventID: "$chosen"), .reply(eventID: "$root")])
    }
    
    @Test
    func aThreadedStickerIsFoundInTheTimelineAsTheSDKReadsNoThreadFromIt() async throws {
        makeViewModel(loadedEvents: ["$sticker": "$root"])
        // The menu offers a plain Reply for a sticker, poll or undecryptable event, even in a thread.
        replyTo("$sticker", isThread: false)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .thread(rootEventID: "$root", latestEventID: "$sticker"))
        #expect(!roomProxy.loadOrFetchEventDetailsForCalled)
    }
    
    @Test
    func aPlainReplyToALoadedEventGoesOutWithoutAskingTheSDK() async throws {
        makeViewModel(loadedEvents: ["$chosen": nil])
        replyTo("$chosen", isThread: false)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .reply(eventID: "$chosen"))
        #expect(!roomProxy.loadOrFetchEventDetailsForCalled)
    }
    
    @Test
    func theTimelineLookupReadsTheThreadOfTheRepliedToItem() {
        var threaded = RoomTimelineItemProperties()
        threaded.isThreaded = true
        threaded.threadRootEventID = "$root"
        let items: [RoomTimelineItemProtocol] = [
            StickerRoomTimelineItem(id: event("$sticker"), body: "Cat", timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                    sender: .init(id: "@bob:gua.test"), imageInfo: .mockImage, properties: threaded),
            TextRoomTimelineItem(id: event("$text"), timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                 sender: .init(id: "@bob:gua.test"), content: .init(body: "Hello"))
        ]
        
        #expect(LoadedReplyTarget(eventID: "$sticker", in: items) == .loaded(threadRootEventID: "$root"))
        #expect(LoadedReplyTarget(eventID: "$text", in: items) == .loaded(threadRootEventID: nil))
        #expect(LoadedReplyTarget(eventID: "$missing", in: items) == .notLoaded)
    }
    
    @Test
    func aThreadedEventTheTimelineHasNotLoadedIsAskedOfTheSDK() async throws {
        makeViewModel()
        let event = TimelineEventSDKMock()
        event.threadRootEventIdReturnValue = "$root"
        roomProxy.loadOrFetchEventDetailsForReturnValue = .success(event)
        // A reply restored from a draft can't tell whether its event is in a thread.
        replyTo("$old", isThread: false)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(roomProxy.loadOrFetchEventDetailsForReceivedEventID == "$old")
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .thread(rootEventID: "$root", latestEventID: "$old"))
    }
    
    @Test
    func aReplyStaysInItsThreadWhenTheChatLeavesItsMessages() async throws {
        makeViewModel(loadedEvents: ["$old": "$root"])
        stickerSender.uploadBodyClosure = { [weak self] _, _ in
            self?.hasTimelineMoved = true
            return .success(StickerImage(url: "mxc://gua.global/uploaded", body: "Cat", info: nil))
        }
        replyTo("$old", isThread: false)
        
        try viewModel.process(composerAction: .sendStickerGlyphs([glyph()]))
        try await waitUntil { self.stickerSender.sendRelationCalled }
        
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .thread(rootEventID: "$root", latestEventID: "$old"))
    }
    
    @Test
    func aReplyToAnEventThatCannotBeLoadedFailsLikeATextReply() async throws {
        makeViewModel()
        roomProxy.loadOrFetchEventDetailsForReturnValue = .failure(.eventNotFound)
        replyTo("$gone", isThread: false)
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
        
        #expect(viewModel.state.bindings.alertInfo?.id == .stickerSendFailed)
        #expect(!stickerSender.sendRelationCalled)
        
        roomProxy.loadOrFetchEventDetailsForReturnValue = .success(TimelineEventSDKMock())
        viewModel.state.bindings.alertInfo?.secondaryButton?.action?()
        try await waitUntil { self.stickerSender.sendRelationCalled }
        #expect(stickerSender.sendRelationReceivedArguments?.relation == .reply(eventID: "$gone"))
    }
    
    @Test
    func failedStickerOffersARetry() async throws {
        stickerSender.sendRelationReturnValue = .failure(.sendFailed(.eventNotFound))
        makeViewModel()
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
        
        #expect(viewModel.state.bindings.alertInfo?.id == .stickerSendFailed)
        #expect(stickersAndGifs.recentStickers.itemsPublisher.value.isEmpty)
        
        stickerSender.sendRelationReturnValue = .success("$sticker")
        viewModel.state.bindings.alertInfo?.secondaryButton?.action?()
        try await waitUntil { !self.stickersAndGifs.recentStickers.itemsPublisher.value.isEmpty }
        #expect(stickerSender.sendRelationCallsCount == 2)
    }
    
    @Test
    func aKeyboardStickerThatFailsIsToldWithThePanelClosed() async throws {
        stickerSender.uploadBodyReturnValue = .failure(.uploadFailed(.invalidMedia))
        makeViewModel()
        let window = try hostChat()
        defer { window.isHidden = true }
        
        try viewModel.process(composerAction: .sendStickerGlyphs([glyph()]))
        try await waitUntil { window.rootViewController?.presentedViewController is UIAlertController }
        
        #expect(viewModel.state.presentation == .hidden)
        #expect(viewModel.state.bindings.alertInfo?.title == UntranslatedL10n.guaStickerSendError)
    }
    
    @Test
    func aKeyboardOrPastedStickerThatWasNotUploadedCanBeTriedAgain() async throws {
        stickerSender.uploadBodyReturnValue = .failure(.uploadFailed(.invalidMedia))
        makeViewModel()
        
        for (index, action) in try [ComposerToolbarViewModelAction.sendStickerGlyphs([glyph()]), .sendPastedSticker(Self.imageData())].enumerated() {
            stickerSender.uploadBodyReturnValue = .failure(.uploadFailed(.invalidMedia))
            viewModel.process(composerAction: action)
            try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
            #expect(viewModel.state.bindings.alertInfo?.id == .stickerSendFailed)
            
            stickerSender.uploadBodyReturnValue = .success(sticker("uploaded"))
            tapTryAgain()
            try await waitUntil { self.stickerSender.sendRelationCallsCount == index + 1 }
        }
        #expect(viewModel.state.bindings.alertInfo == nil)
    }
    
    @Test
    func aStickerWaitingForTryAgainIsNotUploadedOnceTheChatIsEncrypted() async throws {
        stickerSender.uploadBodyReturnValue = .failure(.uploadFailed(.invalidMedia))
        makeViewModel()
        
        for (index, action) in try [ComposerToolbarViewModelAction.sendStickerGlyphs([glyph()]), .sendPastedSticker(Self.imageData())].enumerated() {
            roomProxy.infoPublisher = .init(RoomInfoProxyMock(.init(isEncrypted: false)))
            viewModel.process(composerAction: action)
            try await waitUntil { self.viewModel.state.bindings.alertInfo?.secondaryButton != nil }
            
            roomProxy.infoPublisher = .init(RoomInfoProxyMock(.init(isEncrypted: true)))
            tapTryAgain()
            try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
            
            #expect(viewModel.state.bindings.alertInfo?.secondaryButton == nil)
            #expect(stickerSender.uploadBodyCallsCount == index + 1)
            viewModel.state.bindings.alertInfo = nil
        }
        #expect(!stickerSender.sendRelationCalled)
    }
    
    @Test
    func aPastedStickerThatCannotBeReadIsToldWithoutTryAgain() async throws {
        makeViewModel()
        
        viewModel.process(composerAction: .sendPastedSticker(nil))
        try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
        
        #expect(viewModel.state.bindings.alertInfo?.title == UntranslatedL10n.guaStickerSendError)
        #expect(viewModel.state.bindings.alertInfo?.secondaryButton == nil)
    }
    
    @Test
    func tryAgainSendsEveryStickerThatFailed() async throws {
        stickerSender.sendRelationReturnValue = .failure(.sendFailed(.eventNotFound))
        makeViewModel()
        for name in ["cat", "dog"] {
            viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker(name), shortcode: nil, isFavourite: false)))
        }
        try await waitUntil { self.stickerSender.sendRelationCallsCount == 2 && self.viewModel.state.sendingStickerIDs.isEmpty }
        
        stickerSender.sendRelationReturnValue = .success("$sticker")
        tapTryAgain()
        try await waitUntil { self.stickersAndGifs.recentStickers.itemsPublisher.value.count == 2 }
        
        #expect(Set(stickerSender.sendRelationReceivedInvocations.suffix(2).map(\.image.url)) == ["mxc://gua.global/cat", "mxc://gua.global/dog"])
        #expect(viewModel.state.bindings.alertInfo == nil)
        // One for each tap.
        #expect(actions == [.didStartSendingSticker, .didStartSendingSticker, .didStartSendingSticker])
    }
    
    @Test
    func aStickerWhoseAlertWentAwayIsNotSentWithALaterOne() async throws {
        stickerSender.sendRelationReturnValue = .failure(.sendFailed(.eventNotFound))
        makeViewModel()
        for name in ["cat", "dog"] {
            // The first alert goes away together with the composer that shows it, without a tap on its buttons.
            viewModel.state.bindings.alertInfo = nil
            viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker(name), shortcode: nil, isFavourite: false)))
            try await waitUntil { self.viewModel.state.bindings.alertInfo != nil }
        }
        
        stickerSender.sendRelationReturnValue = .success("$sticker")
        tapTryAgain()
        try await waitUntil { self.viewModel.state.sendingStickerIDs.isEmpty }
        
        #expect(stickerSender.sendRelationReceivedInvocations.map(\.image.url) == ["mxc://gua.global/cat", "mxc://gua.global/dog", "mxc://gua.global/dog"])
    }
    
    @Test
    func aStickerThatFailsAfterTheLayoutChangesOffersTryAgain() async throws {
        stickerSender.sendRelationReturnValue = .failure(.sendFailed(.eventNotFound))
        makeViewModel()
        let compactComposerID = UUID()
        let regularComposerID = UUID()
        viewModel.context.send(viewAction: .chatVisibilityChanged(isVisible: true, composerID: compactComposerID))
        viewModel.context.send(viewAction: .chatVisibilityChanged(isVisible: true, composerID: regularComposerID))
        viewModel.context.send(viewAction: .chatVisibilityChanged(isVisible: false, composerID: compactComposerID))
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.viewModel.state.sendingStickerIDs.isEmpty }
        
        #expect(viewModel.state.bindings.alertInfo?.secondaryButton != nil)
        #expect(!userIndicatorController.submitIndicatorDelayCalled)
    }
    
    @Test
    func aStickerThatFailsAfterTheChatIsLeftIsToldAtOnceAndNotOnTheNextVisit() async throws {
        stickerSender.sendRelationReturnValue = .failure(.sendFailed(.eventNotFound))
        makeViewModel()
        let window = try hostChat()
        defer { window.isHidden = true }
        viewModel.context.send(viewAction: .setPresentation(.compact))
        window.rootViewController = UIViewController()
        try await waitUntil { self.viewModel.state.presentation == .hidden }
        
        viewModel.context.send(viewAction: .sendSticker(StickerPanelItem(section: .recent, image: sticker("cat"), shortcode: nil, isFavourite: false)))
        try await waitUntil { self.userIndicatorController.submitIndicatorDelayCalled }
        
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == UntranslatedL10n.guaStickerSendError)
        #expect(viewModel.state.bindings.alertInfo == nil)
    }
    
    @Test
    func aStickerAnswersTheMessageChosenWhenItWasInserted() async throws {
        makeViewModel(loadedEvents: ["$chosen": nil, "$other": nil])
        stickerSender.uploadBodyClosure = { [weak self] _, _ in
            self?.replyTo("$other", isThread: false)
            return .success(StickerImage(url: "mxc://gua.global/\(UUID().uuidString)", body: "Cat", info: nil))
        }
        
        try viewModel.process(composerAction: .sendStickerGlyphs([glyph()]))
        try await waitUntil { self.stickersAndGifs.recentStickers.itemsPublisher.value.count == 1 }
        replyTo("$chosen", isThread: false)
        try viewModel.process(composerAction: .sendPastedSticker(Self.imageData()))
        try await waitUntil { self.stickersAndGifs.recentStickers.itemsPublisher.value.count == 2 }
        
        #expect(stickerSender.sendRelationReceivedInvocations.map(\.relation) == [nil, .reply(eventID: "$chosen")])
        #expect(!actions.contains(.didSendReply))
    }
    
    @Test
    func theChatMovesWhenStickersAreInsertedAndNotWhenTheyArrive() async throws {
        stickerSender.uploadBodyClosure = { _, _ in
            .success(StickerImage(url: "mxc://gua.global/\(UUID().uuidString)", body: "Cat", info: nil))
        }
        makeViewModel()
        
        try viewModel.process(composerAction: .sendStickerGlyphs([glyph(), glyph()]))
        #expect(actions == [.didStartSendingSticker])
        
        try await waitUntil { self.stickersAndGifs.recentStickers.itemsPublisher.value.count == 2 }
        #expect(actions == [.didStartSendingSticker])
    }
    
    @Test
    func longPressActionsUpdateTheLibraryAndRecents() async throws {
        try JSONEncoder().encode([sticker("cat")]).write(to: directory.appending(path: "data/gua-recent-stickers.json"))
        makeViewModel()
        
        viewModel.context.send(viewAction: .saveSticker(sticker("cat")))
        try await waitUntil { self.stickersAndGifs.library.libraryPublisher.value.images.count == 1 }
        viewModel.context.send(viewAction: .favouriteSticker(sticker("cat")))
        try await waitUntil { self.stickersAndGifs.library.libraryPublisher.value.isFavourite(url: "mxc://gua.global/cat") }
        viewModel.context.send(viewAction: .removeRecentSticker(url: "mxc://gua.global/cat"))
        
        #expect(stickersAndGifs.recentStickers.itemsPublisher.value.isEmpty)
        
        let shortcode = try #require(stickersAndGifs.library.libraryPublisher.value.images.first?.shortcode)
        viewModel.context.send(viewAction: .deleteSticker(shortcode: shortcode))
        #expect(viewModel.state.bindings.alertInfo?.id == .deleteSticker)
        viewModel.state.bindings.alertInfo?.secondaryButton?.action?()
        try await waitUntil { self.stickersAndGifs.library.libraryPublisher.value.images.isEmpty }
        
        #expect(!stickersAndGifs.library.libraryPublisher.value.isFavourite(url: "mxc://gua.global/cat"))
    }
    
    @Test
    func savingPastTheLimitShowsTheLimit() async throws {
        var library = StickerLibrary(contentJSON: nil)
        for index in 0..<StickerLibrary.maxImages {
            try library.add(sticker("s\(index)"), now: Int64(index))
        }
        try Data(library.contentJSON.utf8).write(to: directory.appending(path: "cache/account-data-global.gua.stickers.json"))
        makeViewModel()
        
        viewModel.context.send(viewAction: .saveSticker(sticker("cat")))
        try await waitUntil { self.userIndicatorController.submitIndicatorDelayCalled }
        
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == UntranslatedL10n.guaStickerLimitError(StickerLibrary.maxImages))
    }
    
    @Test
    func sentGifJoinsRecentsWithItsCaptionAndReply() async throws {
        makeViewModel()
        viewModel.process(composerAction: .composerModeChanged(mode: .reply(eventID: "$reply", replyDetails: .loading(eventID: "$reply"), isThread: false)))
        
        viewModel.context.send(viewAction: .openGif(gif("hello")))
        viewModel.context.gifPreview?.caption = "  Hi there "
        viewModel.context.send(viewAction: .sendGif)
        try await waitUntil { self.viewModel.state.bindings.gifPreview == nil }
        
        #expect(gifSender.sendCaptionInReplyToEventIDReceivedArguments?.caption == "Hi there")
        #expect(gifSender.sendCaptionInReplyToEventIDReceivedArguments?.inReplyToEventID == "$reply")
        #expect(stickersAndGifs.recentGifs.itemsPublisher.value == ["hello"])
    }
    
    @Test
    func longPressTogglesAGifFavourite() async throws {
        makeViewModel()
        
        viewModel.context.send(viewAction: .toggleGifFavourite(gif("hello")))
        try await waitUntil { self.viewModel.state.gifFavouriteIDs == ["hello"] }
        viewModel.context.send(viewAction: .toggleGifFavourite(gif("hello")))
        try await waitUntil { self.viewModel.state.gifFavouriteIDs.isEmpty }
    }
    
    @Test
    func glyphsUploadOncePerDevice() async throws {
        stickerSender.uploadBodyReturnValue = .success(sticker("glyph"))
        makeViewModel()
        let glyph = try StickerGlyph(imageContent: Self.imageData(), contentIdentifier: "genmoji-1", contentDescription: "Happy cat")
        
        viewModel.process(composerAction: .sendStickerGlyphs([glyph]))
        try await waitUntil { self.stickerSender.sendRelationCallsCount == 1 }
        viewModel.process(composerAction: .sendStickerGlyphs([glyph]))
        try await waitUntil { self.stickerSender.sendRelationCallsCount == 2 }
        
        #expect(stickerSender.uploadBodyCallsCount == 1)
        #expect(stickerSender.uploadBodyReceivedArguments?.body == "Happy cat")
    }
    
    @Test
    func withGifSearchOffThereIsNoGifTabAndNothingReachesTheProvider() async throws {
        appSettings.guaGifSearchEnabled = false
        appSettings.guaExpressionPanelShowsGifs = true
        makeViewModel()
        
        #expect(!viewModel.state.showsGifs)
        #expect(viewModel.state.tab == .stickers)
        #expect(viewModel.state.openButtonLabel == UntranslatedL10n.guaExpressionOpenNoGifsA11y)
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .selectTab(.gifs))
        viewModel.context.send(viewAction: .updateSearch("cat"))
        viewModel.context.send(viewAction: .selectGifSource(.recent))
        viewModel.context.send(viewAction: .retryGifs)
        viewModel.context.send(viewAction: .openGif(gif("hello")))
        viewModel.context.send(viewAction: .sendGif)
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(viewModel.state.tab == .stickers)
        #expect(viewModel.state.bindings.gifPreview == nil)
        #expect(!gifProvider.trendingPageCalled)
        #expect(!gifProvider.searchPageCalled)
        #expect(!gifProvider.itemsIdsCalled)
        #expect(!gifProvider.dataFromCalled)
        #expect(!gifSender.sendCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func gifSearchIsOffByDefaultAndTheDeveloperOptionTurnsItOn() {
        appSettings = AppSettings.volatile()
        makeViewModel()
        #expect(!viewModel.state.showsGifs)
        #expect(viewModel.state.openButtonLabel == UntranslatedL10n.guaExpressionOpenNoGifsA11y)
        
        let developerOptions = DeveloperOptionsScreenViewModel(developerOptions: appSettings, screenHook: DefaultDeveloperOptionsScreenHook(), clientProxy: nil)
        developerOptions.context.guaGifSearchEnabled = true
        makeViewModel()
        
        #expect(viewModel.state.showsGifs)
        #expect(viewModel.state.openButtonLabel == UntranslatedL10n.guaExpressionOpenA11y)
        #expect(UntranslatedL10n.guaExpressionOpenA11y != UntranslatedL10n.guaExpressionOpenNoGifsA11y)
    }
    
    @Test
    func stickersAreOnByDefaultWhileGifSearchIsOff() {
        let appSettings = AppSettings.volatile()
        #expect(appSettings.guaStickersAndGifsEnabled)
        #expect(!appSettings.guaGifSearchEnabled)
    }
    
    @Test
    func theFlagDecidesWhetherThereIsAPanel() {
        let userSession = UserSessionMock(.init(userSettings: appSettings.userSettings(for: "@me:matrix.org"), stickersAndGifs: makeStickersAndGifs()))
        let timelineController = TimelineControllerMock(.init())
        
        appSettings.guaStickersAndGifsEnabled = false
        #expect(ExpressionPanelViewModel.makeIfEnabled(userSession: userSession, roomProxy: JoinedRoomProxyMock(.init()), timelineController: timelineController, userIndicatorController: userIndicatorController) == nil)
        
        appSettings.guaStickersAndGifsEnabled = true
        #expect(ExpressionPanelViewModel.makeIfEnabled(userSession: userSession, roomProxy: JoinedRoomProxyMock(.init()), timelineController: timelineController, userIndicatorController: userIndicatorController) != nil)
    }
    
    private func event(_ eventID: String) -> TimelineItemIdentifier {
        .event(uniqueID: .init(eventID), eventOrTransactionID: .eventID(eventID))
    }
    
    /// `loadedEvents` maps an event the open timeline holds to the root of its thread, or nil outside a thread.
    private func makeViewModel(threadRootEventID: String? = nil, loadedEvents: [String: String?] = [:], searchDebounce: Duration = .milliseconds(10)) {
        stickersAndGifs = makeStickersAndGifs()
        roomProxy = JoinedRoomProxyMock(.init(name: "Family"))
        roomProxy.loadOrFetchEventDetailsForReturnValue = .success(TimelineEventSDKMock())
        roomProxy.infoPublisher = .init(RoomInfoProxyMock(.init(name: "Family", isEncrypted: false)))
        viewModel = ExpressionPanelViewModel(stickersAndGifs: stickersAndGifs,
                                             roomProxy: roomProxy,
                                             stickerSender: stickerSender,
                                             gifSender: gifSender,
                                             cutoutService: StickerCutoutServiceMock(),
                                             appSettings: appSettings,
                                             threadRootEventID: threadRootEventID,
                                             latestEventID: { "$latest" },
                                             loadedReplyTarget: { [weak self] in
                                                 guard self?.hasTimelineMoved == false else { return .notLoaded }
                                                 return loadedEvents[$0].map { .loaded(threadRootEventID: $0) } ?? .notLoaded
                                             },
                                             mediaProvider: MediaProviderMock(.init()),
                                             userIndicatorController: userIndicatorController,
                                             searchDebounce: searchDebounce)
        viewModel.actions
            .sink { [weak self] in self?.actions.append($0) }
            .store(in: &cancellables)
    }
    
    private func replyTo(_ eventID: String, isThread: Bool) {
        viewModel.process(composerAction: .composerModeChanged(mode: .reply(eventID: eventID, replyDetails: .loading(eventID: eventID), isThread: isThread)))
    }
    
    private func makeStickersAndGifs() -> StickersAndGifs {
        StickersAndGifs(clientProxy: clientProxy,
                        appSettings: appSettings,
                        sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"), cacheDirectory: directory.appending(path: "cache")),
                        gifProvider: gifProvider,
                        packClient: packClient)
    }
    
    private func glyph() throws -> StickerGlyph {
        try StickerGlyph(imageContent: Self.imageData(), contentIdentifier: UUID().uuidString, contentDescription: "Happy cat")
    }
    
    /// What the alert does: it closes and then runs the button's action.
    private func tapTryAgain() {
        let button = viewModel.state.bindings.alertInfo?.secondaryButton
        viewModel.state.bindings.alertInfo = nil
        button?.action?()
    }
    
    private func hostChat() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ChatComposer(expressionPanel: viewModel.context))
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }
    
    private struct ChatComposer: View {
        let expressionPanel: ExpressionPanelViewModelType.Context
        @FocusState private var isFocused: Bool
        
        var body: some View {
            Color.clear
                .expressionPanelHost(expressionPanel, composerFocused: $isFocused)
        }
    }
    
    private func storeStickers(recent: [StickerImage] = [], mine: [StickerImage]) throws {
        try JSONEncoder().encode(recent).write(to: directory.appending(path: "data/gua-recent-stickers.json"))
        var library = StickerLibrary(contentJSON: nil)
        for (index, image) in mine.enumerated() {
            try library.add(image, now: Int64(index))
        }
        try Data(library.contentJSON.utf8).write(to: directory.appending(path: "cache/account-data-global.gua.stickers.json"))
    }
    
    private func sticker(_ name: String, body: String? = nil) -> StickerImage {
        StickerImage(url: "mxc://gua.global/\(name)", body: body ?? name, info: info)
    }
    
    private func gif(_ id: String) -> GifItem {
        let file = GifFile(url: URL(string: "https://static.klipy.com/\(id).webp") ?? .homeDirectory, width: 200, height: 100, size: 1000)
        let still = GifFile(url: URL(string: "https://static.klipy.com/\(id).jpg") ?? .homeDirectory, width: 200, height: 100, size: 100)
        return GifItem(id: id, title: id, renditions: [.sm: GifRendition(name: .sm, animated: file, still: still)])
    }
    
    private static func imageData() throws -> Data {
        let image = StickerPreviewImages.sticker(1)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
