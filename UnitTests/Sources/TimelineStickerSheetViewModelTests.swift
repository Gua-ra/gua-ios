//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

@MainActor
final class TimelineStickerSheetViewModelTests {
    private let image = StickerImage(url: "mxc://gua.global/wave", body: "Waving cat", info: StickerImageInfo(width: 160, height: 160, mimetype: "image/webp", size: 900))
    
    private var clientProxy: ClientProxyMock!
    private let userIndicatorController = UserIndicatorControllerMock()
    private var library: StickerLibrarySetting!
    private var packClient: StickerPackClientMock!
    
    init() {
        clientProxy = ClientProxyMock(.init())
        library = StickerLibrarySetting(clientProxy: clientProxy, cache: InMemoryAccountDataCache())
        packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
    }
    
    @Test
    func savingAddsTheStickerToMyStickers() async throws {
        let viewModel = makeViewModel()
        #expect(!viewModel.state.isSaved)
        
        viewModel.context.send(viewAction: .save)
        try await waitUntil { viewModel.state.isSaved }
        
        #expect(library.libraryPublisher.value.images.map(\.image.url) == [image.url])
        #expect(library.libraryPublisher.value.images.first?.image.body == "Waving cat")
    }
    
    @Test
    func favouriteToggles() async throws {
        let viewModel = makeViewModel()
        
        viewModel.context.send(viewAction: .toggleFavourite)
        try await waitUntil { viewModel.state.isFavourite }
        viewModel.context.send(viewAction: .toggleFavourite)
        try await waitUntil { !viewModel.state.isFavourite }
        
        #expect(library.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func showsThePackItCameFrom() async throws {
        packClient.packEventsRoomIDReturnValue = .success([StickerPackStateEvent(eventType: StickerPack.stableEventType,
                                                                                 stateKey: "cats",
                                                                                 content: .object(["images": .object(["wave": image.json]),
                                                                                                   "pack": .object(["display_name": .string("Cats")])]))])
        let viewModel = makeViewModel()
        
        try await waitUntil { viewModel.state.packName != nil }
        
        #expect(viewModel.state.packName == "Cats")
    }
    
    @Test
    func failedWriteShowsAnError() async throws {
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        let viewModel = makeViewModel()
        
        viewModel.context.send(viewAction: .toggleFavourite)
        try await waitUntil { userIndicatorController.submitIndicatorDelayCalled }
        
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.errorUnknown)
        #expect(!viewModel.state.isFavourite)
    }
    
    @Test
    func timelineStickerKeepsItsInfo() throws {
        let source = try MediaSourceProxy(url: "mxc://gua.global/dance", mimeType: "image/gif")
        let item = StickerRoomTimelineItem(id: .randomEvent,
                                           body: "Dance",
                                           timestamp: .mock,
                                           isOutgoing: false,
                                           isEditable: false,
                                           canBeRepliedTo: true,
                                           sender: .init(id: "@bob:gua.global"),
                                           imageInfo: ImageInfoProxy(source: source, width: 160, height: 120, mimeType: "image/gif", fileSize: 300, isAnimated: true),
                                           blurhash: nil)
        
        let image = try #require(TimelineStickerSheetViewModel.image(for: item))
        
        #expect(image.json == .object(["body": .string("Dance"),
                                       "info": .object(["h": .int(120), "is_animated": .bool(true), "mimetype": .string("image/gif"), "size": .int(300), "w": .int(160)]),
                                       "url": .string("mxc://gua.global/dance")]))
    }
    
    @Test
    func detailsTheSenderLeftOutAreNotMadeUp() throws {
        let source = try MediaSourceProxy(url: "mxc://gua.global/bare", mimeType: nil)
        let item = StickerRoomTimelineItem(id: .randomEvent,
                                           body: " ",
                                           timestamp: .mock,
                                           isOutgoing: false,
                                           isEditable: false,
                                           canBeRepliedTo: true,
                                           sender: .init(id: "@bob:gua.global"),
                                           imageInfo: ImageInfoProxy(source: source, width: nil, height: nil, mimeType: nil, fileSize: 0),
                                           blurhash: nil)
        
        let image = try #require(TimelineStickerSheetViewModel.image(for: item))
        
        #expect(image.json == .object(["info": .object([:]), "url": .string("mxc://gua.global/bare")]))
    }
    
    private func makeViewModel() -> TimelineStickerSheetViewModel {
        TimelineStickerSheetViewModel(image: image,
                                      library: library,
                                      packClient: packClient,
                                      roomProxy: JoinedRoomProxyMock(.init(name: "Family")),
                                      mediaProvider: MediaProviderMock(.init()),
                                      userIndicatorController: userIndicatorController)
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

/// What the timeline offers for a sticker in a chat, by tap and by long press.
@MainActor
final class TimelineStickerActionsTests {
    private let appSettings = AppSettings.volatile()
    private var clientProxy: ClientProxyMock!
    private var library: StickerLibrarySetting!
    private var userIndicatorController: UserIndicatorControllerMock!
    
    init() {
        appSettings.guaStickersAndGifsEnabled = true
    }
    
    @Test
    func aReceivedStickerOpensItsSheetAndCanBeSaved() throws {
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker)
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        
        #expect(viewModel.context.stickerSheetViewModel?.state.image.url == "mxc://gua.global/wave")
        #expect(offersSave(sticker, in: viewModel))
    }
    
    @Test
    func aStickerWithAnEncryptedFileIsNeverOffered() throws {
        let sticker = try makeSticker(isEncrypted: true)
        #expect(sticker.imageInfo.source.url.absoluteString == "mxc://gua.global/wave")
        let viewModel = makeViewModel(sticker)
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        
        #expect(viewModel.context.stickerSheetViewModel == nil)
        #expect(!offersSave(sticker, in: viewModel))
    }
    
    @Test
    func aHiddenStickerIsOfferedOnceItShows() throws {
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker, mediaVisibility: .never)
        #expect(!offersSave(sticker, in: viewModel))
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        #expect(viewModel.context.stickerSheetViewModel == nil)
        #expect(viewModel.state.isStickerRevealed(sticker))
        #expect(offersSave(sticker, in: viewModel))
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        #expect(viewModel.context.stickerSheetViewModel != nil)
    }
    
    @Test
    func aHiddenStickerIsNotSavedByTheMenuAction() async throws {
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker, mediaVisibility: .never)
        
        viewModel.context.send(viewAction: .handleTimelineItemMenuAction(itemID: sticker.id, action: .saveSticker))
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(!clientProxy.setAccountDataTypeContentCalled)
    }
    
    @Test
    func showingOneStickerDoesNotShowAnother() throws {
        let sticker = try makeSticker()
        let other = try makeSticker()
        let viewModel = makeViewModel(sticker, other, mediaVisibility: .never)
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        
        #expect(!offersSave(other, in: viewModel))
    }
    
    @Test
    func yourOwnStickerIsNeverHidden() throws {
        let sticker = try makeSticker(isOutgoing: true)
        let viewModel = makeViewModel(sticker, mediaVisibility: .never)
        
        #expect(offersSave(sticker, in: viewModel))
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        #expect(viewModel.context.stickerSheetViewModel != nil)
    }
    
    @Test
    func nothingIsOfferedWhileStickersAreOff() throws {
        appSettings.guaStickersAndGifsEnabled = false
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker)
        
        viewModel.context.send(viewAction: .mediaTapped(itemID: sticker.id))
        #expect(viewModel.context.stickerSheetViewModel == nil)
        #expect(!offersSave(sticker, in: viewModel))
        
        appSettings.guaStickersAndGifsEnabled = true
        #expect(offersSave(sticker, in: viewModel))
    }
    
    @Test
    func savingFromTheMenuConfirmsItAndIsNotOfferedAgain() async throws {
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker)
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.savedStickerURLs == ["mxc://gua.global/wave"] }
        viewModel.context.send(viewAction: .handleTimelineItemMenuAction(itemID: sticker.id, action: .saveSticker))
        try await deferred.fulfill()
        
        #expect(!offersSave(sticker, in: viewModel))
        #expect(library.libraryPublisher.value.images.first?.image.body == "Waving cat")
        try await waitUntil { userIndicatorController.submitIndicatorDelayCalled }
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == UntranslatedL10n.guaStickerSaved)
    }
    
    @Test
    func aFailedSaveShowsAnError() async throws {
        let sticker = try makeSticker()
        let viewModel = makeViewModel(sticker)
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        
        viewModel.context.send(viewAction: .handleTimelineItemMenuAction(itemID: sticker.id, action: .saveSticker))
        try await waitUntil { userIndicatorController.submitIndicatorDelayCalled }
        
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.errorUnknown)
        #expect(offersSave(sticker, in: viewModel))
    }
    
    private func offersSave(_ sticker: StickerRoomTimelineItem, in viewModel: TimelineViewModel) -> Bool {
        guard let actions = viewModel.state.menuActionProvider(for: sticker).makeActions() else { return false }
        return MessageMenuSections(actions: actions.actions + actions.secondaryActions).primary.contains(.saveSticker)
    }
    
    private func makeSticker(isOutgoing: Bool = false, isEncrypted: Bool = false) throws -> StickerRoomTimelineItem {
        let url = "mxc://gua.global/wave"
        let key = #"{"kty":"oct","key_ops":["encrypt","decrypt"],"alg":"A256CTR","k":"aWF6-32KGYaC3A_FEUCk1Bt0JA37zP0wrStgmdCaW-0","ext":true}"#
        let file = #"{"url":"\#(url)","key":\#(key),"iv":"w+sE15fzSc0AAAAAAAAAAA","hashes":{"sha256":"fdSLu/YkRx3Wyh3KQabP3rd6+SFiKg5lsJZQHtkSAYA"},"v":"v2"}"#
        let source = isEncrypted ? try MediaSource.fromJson(json: #"{"file":\#(file)}"#) : try MediaSource.fromUrl(url: url)
        
        return StickerRoomTimelineItem(id: .randomEvent,
                                       body: "Waving cat",
                                       timestamp: .mock,
                                       isOutgoing: isOutgoing,
                                       isEditable: false,
                                       canBeRepliedTo: true,
                                       sender: .init(id: "@bob:gua.global"),
                                       imageInfo: ImageInfoProxy(source: source, width: 160, height: 160, mimeType: "image/webp", fileSize: 900),
                                       blurhash: nil)
    }
    
    private func makeViewModel(_ stickers: StickerRoomTimelineItem..., mediaVisibility: TimelineMediaVisibility = .always) -> TimelineViewModel {
        clientProxy = ClientProxyMock(.init(timelineMediaVisibility: mediaVisibility))
        userIndicatorController = UserIndicatorControllerMock()
        let userSettings = appSettings.userSettings(for: "@me:gua.global")
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        let stickersAndGifs = StickersAndGifs(clientProxy: clientProxy,
                                              appSettings: appSettings,
                                              sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"),
                                                                                     cacheDirectory: directory.appending(path: "cache")),
                                              packClient: packClient)
        library = stickersAndGifs.library
        
        return TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(name: "Family")),
                                 timelineController: TimelineControllerMock(.init(timelineItems: stickers)),
                                 userSession: UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings, stickersAndGifs: stickersAndGifs)),
                                 mediaPlayerProvider: MediaPlayerProviderMock(),
                                 userIndicatorController: userIndicatorController,
                                 appMediator: AppMediatorMock(.init()),
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 emojiProvider: EmojiProvider(userSettings: userSettings),
                                 linkMetadataProvider: LinkMetadataProvider(),
                                 timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
