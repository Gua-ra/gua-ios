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
    private var homeserverProvider: GifProviderMock!
    private let gifProviders = CurrentValueSubject<[GifProvider], Never>([])
    private let gifProvidersMock = GifProvidersMock()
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
        clientProxy = ClientProxyMock(.init())
        
        gifProvider = GifProviderMock()
        gifProvider.underlyingInfo = KlipyGifProvider.info
        gifProvider.categoriesReturnValue = .success([])
        gifProvider.trendingPageReturnValue = .success(GifPage(items: [gif("trending")], page: 1, hasNext: false))
        gifProvider.searchPageClosure = { [weak self] query, page in
            .success(GifPage(items: [self?.gif(query) ?? .init(id: query, title: query, renditions: [:])], page: page, hasNext: false))
        }
        
        gifProviders.send([gifProvider])
        gifProvidersMock.underlyingProvidersPublisher = gifProviders.asCurrentValuePublisher()
        
        homeserverProvider = GifProviderMock()
        homeserverProvider.underlyingInfo = GifProviderInfo(id: "gua", name: "Gua", searchPlaceholder: nil, attribution: nil, allowedHosts: [])
        homeserverProvider.categoriesReturnValue = .success([GifCategory(id: "greetings", title: "Greetings", cover: nil)])
        homeserverProvider.trendingPageReturnValue = .success(GifPage(items: [gif("g-trending")], page: 1, hasNext: false))
        homeserverProvider.searchPageReturnValue = .success(GifPage(items: [], page: 1, hasNext: false))
        homeserverProvider.categoryIdPageReturnValue = .success(GifPage(items: [gif("g-hello")], page: 1, hasNext: false))
        homeserverProvider.itemsIdsReturnValue = .success([gif("g-stored")])
        
        packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        stickerSender = StickerSenderMock()
        stickerSender.sendRelationReturnValue = .success("$sticker")
        gifSender = GifSenderMock()
        gifSender.sendFromCaptionInReplyToEventIDReturnValue = .success(())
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
    func aPageWithoutGIFsEndsTheList() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProvider.trendingPageReturnValue = .success(GifPage(items: [], page: 1, hasNext: true))
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        
        #expect(!viewModel.state.gifHasNextPage)
    }
    
    @Test
    func theGridAsksForEachPageWhenItsEndIsReached() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProvider.trendingPageClosure = { [weak self] page in
            guard let self else { return .failure(.cancelled) }
            return .success(GifPage(items: (0..<40).map { self.gif("\(page)-\($0)") }, page: page, hasNext: page < 4))
        }
        gifProvider.dataFromReturnValue = .failure(.cancelled)
        makeViewModel()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: GifPanelTab(context: viewModel.context))
        window.isHidden = false
        defer { window.isHidden = true }
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        #expect(gifProvider.trendingPageReceivedInvocations == [1])
        
        for page in 2...4 {
            try await waitUntil {
                window.layoutIfNeeded()
                self.verticalScrollView(in: window)?.scrollToEnd()
                return self.viewModel.state.gifItems.count == page * 40
            }
        }
        #expect(gifProvider.trendingPageReceivedInvocations == [1, 2, 3, 4])
    }
    
    @Test
    func theGridIsDrawnDownToTheEdgeOfThePanel() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        let items = (0..<30).map { self.gif("edge-\($0)", height: 200) }
        gifProvider.trendingPageReturnValue = .success(GifPage(items: items, page: 1, hasNext: true))
        let picture = try Self.imageData()
        gifProvider.dataFromClosure = { _ in
            // The pictures come after the tiles.
            try? await Task.sleep(for: .milliseconds(80))
            return .success(picture)
        }
        makeViewModel()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ExpressionPanel(context: viewModel.context)
            .frame(maxHeight: .infinity, alignment: .bottom))
        window.isHidden = false
        defer { window.isHidden = true }
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()
        
        let grid = try #require(verticalScrollView(in: window))
        for offset in [0, grid.bounds.height] {
            grid.contentOffset.y = offset
            try await waitUntil { self.columnsDrawnToTheEdges(of: grid) == 2 }
        }
        #expect(gifProvider.trendingPageReceivedInvocations == [1])
    }
    
    @Test
    func theHomeserversProviderIsUsedFirstAndTheLastPickedOneIsRemembered() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        #expect(viewModel.state.gifProvider?.id == "gua")
        #expect(viewModel.state.searchPlaceholder == UntranslatedL10n.guaGifsSearchPlaceholder)
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["g-trending"] }
        #expect(!gifProvider.trendingPageCalled)
        
        viewModel.context.send(viewAction: .selectGifProvider(id: "klipy"))
        #expect(viewModel.state.gifItems.isEmpty)
        #expect(viewModel.state.searchPlaceholder == "Search KLIPY")
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["trending"] }
        #expect(homeserverProvider.trendingPageCallsCount == 1)
        
        makeViewModel()
        #expect(viewModel.state.gifProvider?.id == "klipy")
        #expect(viewModel.state.gifProviders.map(\.id) == ["gua", "klipy"])
    }
    
    @Test
    func aSearchNeverMovesToAnotherProvider() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        
        viewModel.context.send(viewAction: .updateSearch("cat"))
        try await waitUntil { self.homeserverProvider.searchPageCalled && self.viewModel.state.gifContent == .loaded }
        #expect(viewModel.state.gifSource == .search("cat"))
        #expect(viewModel.state.gifItems.isEmpty)
        #expect(!gifProvider.searchPageCalled)
        
        viewModel.context.send(viewAction: .selectGifProvider(id: "klipy"))
        #expect(viewModel.state.searchText.isEmpty)
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["trending"] }
        #expect(viewModel.state.gifSource == .trending)
        
        viewModel.context.send(viewAction: .updateSearch("dog"))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["dog"] }
        gifProviders.send([homeserverProvider])
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["g-trending"] }
        #expect(gifProvider.searchPageReceivedInvocations.map(\.query) == ["dog"])
        #expect(homeserverProvider.searchPageReceivedInvocations.map(\.query) == ["cat"])
    }
    
    @Test
    func aStickerSearchNeverReachesAGifProvider() async throws {
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .updateSearch("cat"))
        
        viewModel.context.send(viewAction: .selectTab(.gifs))
        #expect(viewModel.state.searchText.isEmpty)
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["trending"] }
        
        viewModel.context.send(viewAction: .updateSearch("dog"))
        viewModel.context.send(viewAction: .selectTab(.stickers))
        #expect(viewModel.state.searchText == "cat")
        try await Task.sleep(for: .milliseconds(400))
        #expect(!gifProvider.searchPageCalled)
        
        viewModel.context.send(viewAction: .selectTab(.gifs))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["dog"] }
        #expect(gifProvider.searchPageReceivedInvocations.map(\.query) == ["dog"])
    }
    
    @Test
    func aGifSearchDoesNotReachAnotherProviderFromTheStickerTab() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .updateSearch("cat"))
        try await waitUntil { self.homeserverProvider.searchPageCalled }
        viewModel.context.send(viewAction: .selectTab(.stickers))
        
        gifProviders.send([gifProvider])
        viewModel.context.send(viewAction: .selectTab(.gifs))
        
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["trending"] }
        #expect(viewModel.state.searchText.isEmpty)
        #expect(!gifProvider.searchPageCalled)
    }
    
    @Test
    func aStickerSearchStaysWhenTheListOfProvidersChanges() {
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .updateSearch("cat"))
        
        gifProviders.send([gifProvider])
        
        #expect(viewModel.state.gifProvider?.id == "klipy")
        #expect(viewModel.state.searchText == "cat")
    }
    
    @Test
    func aFailureNeverAsksAnotherProvider() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        homeserverProvider.trendingPageReturnValue = .failure(.server(status: 503))
        homeserverProvider.searchPageReturnValue = .failure(.network(URLError(.timedOut)))
        homeserverProvider.categoriesReturnValue = .failure(.server(status: 503))
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .failed }
        viewModel.context.send(viewAction: .retryGifs)
        try await waitUntil { self.homeserverProvider.trendingPageCallsCount == 2 && self.viewModel.state.gifContent == .failed }
        viewModel.context.send(viewAction: .updateSearch("cat"))
        try await waitUntil { self.homeserverProvider.searchPageCalled && self.viewModel.state.gifContent == .failed }
        
        #expect(viewModel.state.gifProvider?.id == "gua")
        #expect(!gifProvider.trendingPageCalled)
        #expect(!gifProvider.searchPageCalled)
        #expect(!gifProvider.categoriesCalled)
    }
    
    @Test
    func categoriesOfTheProviderInUseCanBePicked() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifCategories.map(\.id) == ["greetings"] }
        viewModel.context.send(viewAction: .selectGifSource(.category(id: "greetings")))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["g-hello"] }
        #expect(homeserverProvider.categoryIdPageReceivedArguments?.id == "greetings")
        
        viewModel.context.send(viewAction: .selectGifProvider(id: "klipy"))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        #expect(viewModel.state.gifSource == .trending)
        #expect(viewModel.state.gifCategories.isEmpty)
        #expect(!gifProvider.categoryIdPageCalled)
    }
    
    @Test
    func recentsAndFavouritesBelongToTheirProvider() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        try JSONEncoder().encode(["wave"]).write(to: directory.appending(path: "data/gua-recent-gifs.json"))
        try Data(#"{"favourites":[{"id":"g-stored","p":"gua"},{"id":"hello","p":"klipy"},{"id":"x","p":"another"}],"v":1}"#.utf8)
            .write(to: directory.appending(path: "cache/account-data-global.gua.gifs.json"))
        gifProviders.send([homeserverProvider, gifProvider])
        makeViewModel()
        #expect(viewModel.state.gifFavouriteIDs == ["g-stored"])
        
        viewModel.context.send(viewAction: .selectGifSource(.favourites))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        #expect(homeserverProvider.itemsIdsReceivedInvocations == [["g-stored"]])
        viewModel.context.send(viewAction: .openGif(gif("g-hello")))
        viewModel.context.send(viewAction: .sendGif)
        try await waitUntil { self.viewModel.state.bindings.gifPreview == nil }
        #expect(gifSender.sendFromCaptionInReplyToEventIDReceivedArguments?.provider.id == "gua")
        #expect(stickersAndGifs.recentGifs(provider: "gua").itemsPublisher.value == ["g-hello"])
        #expect(stickersAndGifs.recentGifs(provider: "klipy").itemsPublisher.value == ["wave"])
        
        viewModel.context.send(viewAction: .selectGifProvider(id: "klipy"))
        #expect(viewModel.state.gifFavouriteIDs == ["hello"])
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["trending"] }
        #expect(!gifProvider.itemsIdsCalled)
    }
    
    @Test
    func withoutAProviderThereIsNoGifTabUntilOneArrives() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        gifProviders.send([])
        makeViewModel()
        #expect(!viewModel.state.showsGifs)
        #expect(viewModel.state.tab == .stickers)
        
        gifProviders.send([homeserverProvider])
        #expect(viewModel.state.showsGifs)
        #expect(viewModel.state.tab == .gifs)
        #expect(!homeserverProvider.trendingPageCalled)
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        viewModel.context.send(viewAction: .openGif(gif("hello")))
        gifProviders.send([])
        
        #expect(!viewModel.state.showsGifs)
        #expect(viewModel.state.tab == .stickers)
        #expect(viewModel.state.gifItems.isEmpty)
        #expect(viewModel.state.bindings.gifPreview == nil)
        #expect(appSettings.guaExpressionPanelShowsGifs)
    }
    
    @Test
    func aProviderThatArrivesLateLeavesWhatIsOnScreen() async throws {
        makeViewModel()
        viewModel.context.send(viewAction: .setPresentation(.compact))
        #expect(gifProvidersMock.retryIfNeededCallsCount == 1)
        viewModel.context.send(viewAction: .selectTab(.gifs))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        
        gifProviders.send([homeserverProvider, gifProvider])
        
        #expect(viewModel.state.gifProviders.count == 2)
        #expect(viewModel.state.gifProvider?.id == "klipy")
        #expect(viewModel.state.gifItems.map(\.id) == ["trending"])
        #expect(!homeserverProvider.trendingPageCalled)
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
    func recentGifsAreAskedForInThisDevicesOrder() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        try JSONEncoder().encode(["second", "gone", "first"]).write(to: directory.appending(path: "data/gua-recent-gifs.json"))
        gifProvider.itemsIdsReturnValue = .success([gif("second"), gif("first")])
        makeViewModel()
        
        viewModel.context.send(viewAction: .selectGifSource(.recent))
        try await waitUntil { self.viewModel.state.gifContent == .loaded }
        
        #expect(gifProvider.itemsIdsReceivedInvocations == [["second", "gone", "first"]])
        #expect(viewModel.state.gifItems.map(\.id) == ["second", "first"])
        #expect(stickersAndGifs.recentGifs(provider: "klipy").itemsPublisher.value == ["second", "gone", "first"])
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
        
        #expect(gifSender.sendFromCaptionInReplyToEventIDReceivedArguments?.caption == "Hi there")
        #expect(gifSender.sendFromCaptionInReplyToEventIDReceivedArguments?.inReplyToEventID == "$reply")
        #expect(stickersAndGifs.recentGifs(provider: "klipy").itemsPublisher.value == ["hello"])
    }
    
    @Test
    func aGifThatWasNotSentStaysInItsPreviewWhichSaysSo() async throws {
        gifSender.sendFromCaptionInReplyToEventIDReturnValue = .failure(.noRendition)
        makeViewModel()
        viewModel.context.send(viewAction: .openGif(gif("hello")))
        viewModel.context.send(viewAction: .sendGif)
        
        try await waitUntil { self.viewModel.context.gifPreviewAlertInfo != nil }
        #expect(viewModel.context.gifPreviewAlertInfo?.title == UntranslatedL10n.guaGifSendError)
        #expect(viewModel.context.gifPreview?.isSending == false)
        #expect(viewModel.context.alertInfo == nil)
        #expect(stickersAndGifs.recentGifs(provider: "klipy").itemsPublisher.value.isEmpty)
    }
    
    @Test
    func aFailedSendIsAlsoSaidWhenThePreviewWasClosed() async throws {
        gifSender.sendFromCaptionInReplyToEventIDClosure = { [weak self] _, _, _, _ in
            self?.viewModel.context.gifPreview = nil
            return .failure(.noRendition)
        }
        makeViewModel()
        viewModel.context.send(viewAction: .openGif(gif("hello")))
        viewModel.context.send(viewAction: .sendGif)
        
        try await waitUntil { self.viewModel.context.alertInfo != nil }
        #expect(viewModel.context.alertInfo?.title == UntranslatedL10n.guaGifSendError)
        #expect(viewModel.context.gifPreviewAlertInfo == nil)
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
    func aGifTakenOutOfTheFavouritesLeavesTheirGrid() async throws {
        appSettings.guaExpressionPanelShowsGifs = true
        try Data(#"{"favourites":[{"id":"g-stored","p":"gua"},{"id":"g-other","p":"gua"}],"v":1}"#.utf8)
            .write(to: directory.appending(path: "cache/account-data-global.gua.gifs.json"))
        homeserverProvider.itemsIdsReturnValue = .success([gif("g-stored"), gif("g-other")])
        gifProviders.send([homeserverProvider])
        makeViewModel()
        viewModel.context.send(viewAction: .selectGifSource(.favourites))
        try await waitUntil { self.viewModel.state.gifItems.count == 2 }
        
        viewModel.context.send(viewAction: .toggleGifFavourite(gif("g-stored")))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["g-other"] }
        
        viewModel.context.send(viewAction: .selectGifSource(.trending))
        try await waitUntil { self.viewModel.state.gifItems.map(\.id) == ["g-trending"] }
        viewModel.context.send(viewAction: .toggleGifFavourite(gif("g-other")))
        try await waitUntil { self.viewModel.state.gifFavouriteIDs.isEmpty }
        #expect(viewModel.state.gifItems.map(\.id) == ["g-trending"])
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
    func withoutAProviderThereIsNoGifTabAndNothingIsSent() async throws {
        gifProviders.send([])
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
        #expect(!gifSender.sendFromCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func gifSearchIsOffByDefaultAndTheDeveloperOptionTurnsItOn() async throws {
        appSettings.guaStickersAndGifsEnabled = true
        let discovery = GifServiceDiscoveryMock()
        discovery.providerServerNameReturnValue = .success(homeserverProvider)
        makeViewModel(gifProviders: GifProviders(appSettings: appSettings, serverName: { "example.org" }, discovery: discovery, builtInProvider: nil))
        try await Task.sleep(for: .milliseconds(50))
        #expect(!viewModel.state.showsGifs)
        #expect(!discovery.providerServerNameCalled)
        #expect(viewModel.state.openButtonLabel == UntranslatedL10n.guaExpressionOpenNoGifsA11y)
        
        let developerOptions = DeveloperOptionsScreenViewModel(developerOptions: appSettings, screenHook: DefaultDeveloperOptionsScreenHook(), clientProxy: nil)
        developerOptions.context.guaGifSearchEnabled = true
        
        try await waitUntil { self.viewModel.state.showsGifs }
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
    private func makeViewModel(threadRootEventID: String? = nil,
                               loadedEvents: [String: String?] = [:],
                               gifProviders: GifProvidersProtocol? = nil,
                               searchDebounce: Duration = .milliseconds(10)) {
        stickersAndGifs = makeStickersAndGifs(gifProviders: gifProviders)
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
    
    private func makeStickersAndGifs(gifProviders: GifProvidersProtocol? = nil) -> StickersAndGifs {
        StickersAndGifs(clientProxy: clientProxy,
                        appSettings: appSettings,
                        sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"), cacheDirectory: directory.appending(path: "cache")),
                        gifProviders: gifProviders ?? gifProvidersMock,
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
    
    private func gif(_ id: String, height: Int = 100) -> GifItem {
        let file = GifFile(url: URL(string: "https://static.klipy.com/\(id).webp") ?? .homeDirectory, width: 200, height: height, size: 1000)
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
    
    private func verticalScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView, scrollView.contentSize.height > scrollView.bounds.height {
            return scrollView
        }
        return view.subviews.lazy.compactMap { self.verticalScrollView(in: $0) }.first
    }
    
    /// How many of the grid's columns have pictures from its upper to its lower edge, with no more than the space between two tiles left out.
    private func columnsDrawnToTheEdges(of grid: UIScrollView) -> Int {
        let pictures = subviews(of: grid)
            .filter { ($0 as? UIImageView)?.image != nil }
            .map { $0.convert($0.bounds, to: grid) }
            .filter { $0.width > 100 && $0.intersects(grid.bounds) }
        return Dictionary(grouping: pictures) { $0.midX < grid.bounds.midX }.values.count { column in
            var edge = grid.bounds.minY
            for picture in column.sorted(using: KeyPathComparator(\.minY)) where picture.minY - edge <= 9 {
                edge = picture.maxY
            }
            return grid.bounds.maxY - edge <= 9
        }
    }
    
    private func subviews(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + subviews(of: $0) }
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

private extension UIScrollView {
    func scrollToEnd() {
        contentOffset.y = max(contentSize.height - bounds.height, 0)
    }
}
