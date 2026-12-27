//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import SwiftUI

typealias ExpressionPanelViewModelType = StateStoreViewModelV2<ExpressionPanelViewState, ExpressionPanelViewAction>

final class ExpressionPanelViewModel: ExpressionPanelViewModelType, ExpressionPanelViewModelProtocol {
    private let stickersAndGifs: StickersAndGifs
    private let roomProxy: JoinedRoomProxyProtocol
    private let stickerSender: StickerSenderProtocol
    private let gifSender: GifSenderProtocol
    private let cutoutService: StickerCutoutServiceProtocol
    private let appSettings: AppSettings
    private let threadRootEventID: String?
    private let latestEventID: () -> String?
    private let loadedReplyTarget: (_ eventID: String) -> LoadedReplyTarget
    private let userIndicatorController: UserIndicatorControllerProtocol
    private let searchDebounce: Duration
    
    private var composerMode: ComposerMode = .default
    private var packs: [StickerPack] = []
    private var hasLoadedPacks = false
    private var gifBrowseSource: GifPanelSource = .trending
    private var gifTask: Task<Void, Never>?
    private var gifSearchTask: Task<Void, Never>?
    /// Kept apart from the text on screen, so that no GIF provider is asked for what was typed in the sticker search.
    private var otherTabSearchText = ""
    private var gifCategoriesTask: Task<Void, Never>?
    private var unreadChatGifs: [ChatGifEntry] = []
    
    private let actionsSubject: PassthroughSubject<ExpressionPanelViewModelAction, Never> = .init()
    var actions: AnyPublisher<ExpressionPanelViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(stickersAndGifs: StickersAndGifs,
         roomProxy: JoinedRoomProxyProtocol,
         stickerSender: StickerSenderProtocol,
         gifSender: GifSenderProtocol,
         cutoutService: StickerCutoutServiceProtocol,
         appSettings: AppSettings,
         threadRootEventID: String?,
         latestEventID: @escaping () -> String?,
         loadedReplyTarget: @escaping (_ eventID: String) -> LoadedReplyTarget,
         mediaProvider: MediaProviderProtocol?,
         contentScannerService: ContentScannerServiceProtocol? = nil,
         userIndicatorController: UserIndicatorControllerProtocol,
         searchDebounce: Duration = .milliseconds(300)) {
        self.stickersAndGifs = stickersAndGifs
        self.roomProxy = roomProxy
        self.stickerSender = stickerSender
        self.gifSender = gifSender
        self.cutoutService = cutoutService
        self.appSettings = appSettings
        self.threadRootEventID = threadRootEventID
        self.latestEventID = latestEventID
        self.loadedReplyTarget = loadedReplyTarget
        self.userIndicatorController = userIndicatorController
        self.searchDebounce = searchDebounce
        
        super.init(initialViewState: ExpressionPanelViewState(), mediaProvider: mediaProvider, contentScannerService: contentScannerService)
        
        stickersAndGifs.library.libraryPublisher
            .sink { [weak self] _ in self?.rebuildStickerSections() }
            .store(in: &cancellables)
        stickersAndGifs.recentStickers.itemsPublisher
            .sink { [weak self] _ in self?.rebuildStickerSections() }
            .store(in: &cancellables)
        stickersAndGifs.gifProviders.providersPublisher
            .sink { [weak self] in self?.updateGifProviders($0) }
            .store(in: &cancellables)
        stickersAndGifs.gifFavourites.favouritesPublisher
            .sink { [weak self] in self?.updateGifFavourites($0) }
            .store(in: &cancellables)
        stickersAndGifs.chatGifs.mediaVisibilityChanges
            .sink { [weak self] in self?.refreshChatGifs() }
            .store(in: &cancellables)
    }
    
    static func makeIfEnabled(userSession: UserSessionProtocol,
                              roomProxy: JoinedRoomProxyProtocol,
                              timelineController: TimelineControllerProtocol,
                              userIndicatorController: UserIndicatorControllerProtocol) -> ExpressionPanelViewModel? {
        guard userSession.userSettings.app.guaStickersAndGifsEnabled else { return nil }
        
        let stickersAndGifs = userSession.stickersAndGifs
        return ExpressionPanelViewModel(stickersAndGifs: stickersAndGifs,
                                        roomProxy: roomProxy,
                                        stickerSender: StickerSender(roomProxy: roomProxy, clientProxy: userSession.clientProxy),
                                        gifSender: GifSender(timelineController: timelineController),
                                        cutoutService: StickerCutoutService(),
                                        appSettings: userSession.userSettings.app,
                                        threadRootEventID: timelineController.timelineKind.threadRootEventID,
                                        latestEventID: {
                                            timelineController.timelineItems.reversed().lazy
                                                .compactMap { ($0 as? EventBasedTimelineItemProtocol)?.id.eventID }
                                                .first
                                        },
                                        loadedReplyTarget: { LoadedReplyTarget(eventID: $0, in: timelineController.timelineItems) },
                                        mediaProvider: userSession.mediaProvider,
                                        contentScannerService: userSession.contentScannerService,
                                        userIndicatorController: userIndicatorController)
    }
    
    override func process(viewAction: ExpressionPanelViewAction) {
        guard state.showsGifs || !viewAction.needsGifs else { return }
        
        switch viewAction {
        case .setPresentation(let presentation):
            setPresentation(presentation)
        case .keyboardHeightChanged(let height):
            state.keyboardHeight = height
        case .selectTab(let tab):
            selectTab(tab)
        case .updateSearch(let text):
            updateSearch(text)
        case .sendSticker(let item):
            send(item.image, tileID: item.id)
        case .favouriteSticker(let image):
            Task { await updateLibrary { await $0.favourite(image) } }
        case .unfavouriteSticker(let url):
            Task { await updateLibrary { await $0.unfavourite(url: url) } }
        case .removeRecentSticker(let url):
            stickersAndGifs.recentStickers.remove(id: url)
        case .deleteSticker(let shortcode):
            confirmDelete(shortcode: shortcode)
        case .saveSticker(let image):
            Task { await save(image) }
        case .createSticker:
            state.bindings.isPhotoPickerPresented = true
        case .pickedPhoto(let data):
            openEditor(with: data)
        case .selectGifProvider(let id):
            selectGifProvider(id: id)
        case .selectGifSource(let source):
            selectGifSource(source)
        case .loadMoreGifs:
            loadMoreGifs()
        case .retryGifs:
            loadGifs(reset: true)
            loadGifCategories()
        case .openGif(let item):
            state.bindings.gifPreview = GifPreview(content: .item(item))
        case .toggleGifFavourite(let item):
            Task { await toggleFavourite(item) }
        case .sendGif:
            Task { await sendGif() }
        case .openChatGif(let gif):
            state.bindings.gifPreview = GifPreview(content: .chatGif(gif))
        case .hideGifsFromChat(let gif):
            stickersAndGifs.chatGifs.hideRoom(id: gif.entry.roomID)
            loadGifs(reset: true)
        case .showHiddenChatsGifs:
            stickersAndGifs.chatGifs.showHiddenRooms()
            updateChatGifsMenu()
        case .clearChatGifs:
            confirmClearChatGifs()
        }
    }
    
    func process(composerAction: ComposerToolbarViewModelAction) {
        switch composerAction {
        case .composerModeChanged(let mode):
            composerMode = mode
        case .sendStickerGlyphs(let glyphs):
            sendGlyphs(glyphs)
        case .sendPastedSticker(let data):
            sendPastedSticker(data)
        default:
            break
        }
    }
    
    private func sendGlyphs(_ glyphs: [StickerGlyph]) {
        Task {
            for glyph in glyphs {
                guard let image = await uploadedImage(for: glyph) else {
                    state.bindings.alertInfo = sendFailedAlert
                    return
                }
                await sendNow(image, tileID: nil)
            }
        }
    }
    
    private func sendPastedSticker(_ data: Data) {
        Task {
            guard let file = StickerGlyph.largestImage(in: data).flatMap(StickerImageEncoder.stickerFile(from:)),
                  case .success(let image) = await stickerSender.upload(file, body: StickerMessageContent.defaultBody) else {
                state.bindings.alertInfo = sendFailedAlert
                return
            }
            await sendNow(image, tileID: nil)
        }
    }
    
    private func setPresentation(_ presentation: ExpressionPanelPresentation) {
        let isOpening = state.presentation == .hidden
        state.presentation = presentation
        guard presentation != .hidden else { return }
        
        if !hasLoadedPacks {
            hasLoadedPacks = true
            Task { await loadPacks() }
        }
        stickersAndGifs.gifProviders.retryIfNeeded()
        if isOpening {
            dropChatGifs()
        }
        if state.tab == .gifs {
            showGifs()
        }
    }
    
    private func selectTab(_ tab: ExpressionPanelTab) {
        if tab != state.tab {
            dropChatGifs()
            swapSearchText()
        }
        state.tab = tab
        appSettings.guaExpressionPanelShowsGifs = tab == .gifs
        if tab == .gifs {
            showGifs()
        }
    }
    
    private func swapSearchText() {
        gifSearchTask?.cancel()
        swap(&state.searchText, &otherTabSearchText)
        rebuildStickerSections()
    }
    
    private func updateSearch(_ text: String) {
        state.searchText = text
        rebuildStickerSections()
        
        guard state.tab == .gifs else { return }
        gifSearchTask?.cancel()
        gifSearchTask = Task { [weak self, searchDebounce] in
            try? await Task.sleep(for: searchDebounce)
            guard !Task.isCancelled else { return }
            self?.applyGifSearch()
        }
    }
    
    private func rebuildStickerSections() {
        let library = stickersAndGifs.library.libraryPublisher.value
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        func items(_ section: StickerPanelSection.ID, _ entries: [(image: StickerImage, shortcode: String?)]) -> [StickerPanelItem] {
            entries
                .filter { Self.matches(query, image: $0.image, shortcode: $0.shortcode) }
                .map { StickerPanelItem(section: section, image: $0.image, shortcode: $0.shortcode, isFavourite: library.isFavourite(url: $0.image.url)) }
        }
        
        let recent = StickerPanelSection(id: .recent,
                                         title: UntranslatedL10n.guaExpressionRecent,
                                         iconURL: nil,
                                         items: items(.recent, stickersAndGifs.recentStickers.itemsPublisher.value.map { ($0, nil) }))
        let favourites = StickerPanelSection(id: .favourites,
                                             title: UntranslatedL10n.guaExpressionFavourites,
                                             iconURL: nil,
                                             items: items(.favourites, library.favourites.map { ($0, nil) }))
        let mine = StickerPanelSection(id: .mine,
                                       title: UntranslatedL10n.guaStickersMine,
                                       iconURL: library.images.first?.image.url,
                                       items: items(.mine, library.images.map { ($0.image, $0.shortcode) }))
        let packSections = packs.map { pack in
            StickerPanelSection(id: .pack(pack.id),
                                title: pack.displayName,
                                iconURL: pack.avatarURL,
                                items: items(.pack(pack.id), pack.stickers.map { ($0.image, $0.shortcode) }))
        }
        
        state.stickerSections = [recent] + ([favourites, mine] + packSections).filter { !$0.items.isEmpty }
    }
    
    static func matches(_ query: String, image: StickerImage, shortcode: String?) -> Bool {
        guard !query.isEmpty else { return true }
        return [image.body, shortcode].compactMap { $0 }.contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
    
    private func loadPacks() async {
        guard case .success(let events) = await stickersAndGifs.packClient.packEvents(roomID: roomProxy.id) else { return }
        let info = roomProxy.infoPublisher.value
        packs = events.map { event in
            StickerPack(eventType: event.eventType,
                        stateKey: event.stateKey,
                        content: event.content,
                        roomName: info.displayName ?? "",
                        roomAvatarURL: info.avatarURL?.absoluteString)
        }
        .filter { !$0.stickers.isEmpty }
        rebuildStickerSections()
    }
    
    private func send(_ image: StickerImage, tileID: String?) {
        if let tileID {
            guard !state.sendingStickerIDs.contains(tileID) else { return }
            state.sendingStickerIDs.insert(tileID)
        }
        Task { await sendNow(image, tileID: tileID) }
    }
    
    private func sendNow(_ image: StickerImage, tileID: String?) async {
        let replyEventID = composerMode.replyEventID
        let result: Result<String, StickerSenderError> = switch await stickerRelation(replyingTo: replyEventID) {
        case .success(let relation):
            await stickerSender.send(image.essentials, relation: relation)
        case .failure(let error):
            .failure(error)
        }
        if let tileID {
            state.sendingStickerIDs.remove(tileID)
        }
        
        switch result {
        case .success:
            stickersAndGifs.recentStickers.add(image.essentials)
            if replyEventID != nil {
                actionsSubject.send(.didSendReply)
            }
        case .failure:
            state.bindings.alertInfo = AlertInfo(id: .stickerSendFailed,
                                                 title: UntranslatedL10n.guaStickerSendError,
                                                 primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                                 secondaryButton: .init(title: L10n.actionTryAgain) { [weak self] in
                                                     self?.send(image, tileID: tileID)
                                                 })
        }
    }
    
    /// Carries what a text sent from the same place carries. From the chat, a reply to an event of a thread joins that thread
    /// as a fallback reply; in a thread view, a chosen reply is a real one. A thread root is not in its own thread.
    private func stickerRelation(replyingTo replyEventID: String?) async -> Result<StickerRelation?, StickerSenderError> {
        guard let replyEventID else {
            return .success(threadRootEventID.map { .thread(rootEventID: $0, latestEventID: latestEventID() ?? $0) })
        }
        if let threadRootEventID {
            return .success(.threadReply(rootEventID: threadRootEventID, eventID: replyEventID))
        }
        return await threadRoot(of: replyEventID).map { rootEventID in
            rootEventID.map { .thread(rootEventID: $0, latestEventID: replyEventID) } ?? .reply(eventID: replyEventID)
        }
    }
    
    /// The timeline is asked first, as the SDK reads no thread from an `m.sticker` event.
    /// A replied-to event that can't be loaded fails the send, as it does for a text reply.
    private func threadRoot(of eventID: String) async -> Result<String?, StickerSenderError> {
        switch loadedReplyTarget(eventID) {
        case .loaded(let threadRootEventID):
            return .success(threadRootEventID)
        case .notLoaded:
            return await roomProxy.loadOrFetchEventDetails(for: eventID)
                .map { $0.threadRootEventId() }
                .mapError(StickerSenderError.sendFailed)
        }
    }
    
    private func uploadedImage(for glyph: StickerGlyph) async -> StickerImage? {
        if let image = stickersAndGifs.glyphCache.image(forContentIdentifier: glyph.contentIdentifier) {
            return image
        }
        guard let file = glyph.stickerFile(), case .success(let image) = await stickerSender.upload(file, body: glyph.body) else {
            return nil
        }
        stickersAndGifs.glyphCache.store(image, forContentIdentifier: glyph.contentIdentifier)
        return image
    }
    
    private func updateLibrary(_ update: (StickerLibrarySetting) async -> Result<Void, StickerLibraryUpdateError>) async {
        if case .failure(let error) = await update(stickersAndGifs.library) {
            showLibraryError(error.message)
        }
    }
    
    private func save(_ image: StickerImage) async {
        if case .failure(let error) = await stickersAndGifs.library.add(image) {
            showLibraryError(error.message)
        }
    }
    
    private func confirmDelete(shortcode: String) {
        state.bindings.alertInfo = AlertInfo(id: .deleteSticker,
                                             title: UntranslatedL10n.guaStickerDeleteTitle,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionDelete, role: .destructive) { [weak self] in
                                                 Task { await self?.updateLibrary { await $0.delete(shortcode: shortcode) } }
                                             })
    }
    
    private func openEditor(with data: Data) {
        guard let photo = StickerEditorScreenViewModel.photo(from: data) else { return }
        
        let editor = StickerEditorScreenViewModel(photo: photo, cutoutService: cutoutService, appSettings: appSettings) { [weak self] file, body, send in
            await self?.saveCreatedSticker(file, body: body, send: send) ?? .failure(.failed)
        }
        editor.actions
            .sink { [weak self] action in
                switch action {
                case .dismiss:
                    self?.state.bindings.stickerEditor = nil
                }
            }
            .store(in: &cancellables)
        state.bindings.stickerEditor = editor
    }
    
    private func saveCreatedSticker(_ file: StickerFile, body: String, send: Bool) async -> Result<Void, StickerEditorError> {
        guard stickersAndGifs.library.libraryPublisher.value.images.count < StickerLibrary.maxImages else {
            return .failure(.limitReached)
        }
        guard case .success(let image) = await stickerSender.upload(file, body: body) else {
            return .failure(.failed)
        }
        
        switch await stickersAndGifs.library.add(image) {
        case .success(let item):
            if send {
                self.send(item.image, tileID: nil)
            }
            return .success(())
        case .failure(.limitReached):
            return .failure(.limitReached)
        case .failure(.writeFailed):
            return .failure(.failed)
        }
    }
    
    /// The list also changes while the panel is open: when the homeserver answers late, and when GIF search is switched on or off.
    private func updateGifProviders(_ providers: [GifProvider]) {
        let isOpen = state.presentation != .hidden
        // Someone who is looking at a provider's GIFs stays there, whatever was added to the list.
        let current = isOpen && state.tab == .gifs ? providers.first { $0.id == state.gifProvider?.id } : nil
        let lastPicked = providers.first { $0.id == appSettings.guaGifProviderID }
        
        let hadGifs = state.showsGifs
        state.gifProviders = providers
        guard let provider = current ?? lastPicked ?? providers.first else {
            removeGifs()
            return
        }
        if !hadGifs, !isOpen, appSettings.guaExpressionPanelShowsGifs {
            state.tab = .gifs
        }
        if provider.id != state.gifProvider?.id {
            useGifProvider(provider)
        }
    }
    
    private func selectGifProvider(id: String) {
        guard id != state.gifProvider?.id, let provider = state.gifProviders.first(where: { $0.id == id }) else { return }
        appSettings.guaGifProviderID = id
        useGifProvider(provider)
    }
    
    private func useGifProvider(_ provider: GifProvider) {
        cancelGifTasks()
        state.gifProvider = provider
        state.gifCategories = []
        state.gifItems = []
        state.gifHasNextPage = false
        state.gifContent = .loading
        updateGifFavourites(stickersAndGifs.gifFavourites.favouritesPublisher.value)
        // The tab starts over, so that no provider is asked for what was typed or picked in another.
        gifBrowseSource = .trending
        if state.tab == .stickers {
            otherTabSearchText = ""
        } else if !state.searchText.isEmpty {
            state.searchText = ""
            rebuildStickerSections()
        }
        if state.presentation != .hidden, state.tab == .gifs {
            showGifs()
        }
    }
    
    private func removeGifs() {
        cancelGifTasks()
        state.gifProvider = nil
        state.gifItems = []
        state.chatGifs = []
        if state.tab == .gifs {
            swapSearchText()
        }
        otherTabSearchText = ""
        state.tab = .stickers
        state.bindings.gifPreview = nil
    }
    
    private func cancelGifTasks() {
        gifTask?.cancel()
        gifTask = nil
        gifSearchTask?.cancel()
        gifCategoriesTask?.cancel()
        gifCategoriesTask = nil
    }
    
    private func updateGifFavourites(_ favourites: GifFavourites) {
        state.gifFavouriteIDs = Set(state.gifProvider.map { favourites.ids(provider: $0.id) } ?? [])
        if state.gifSource == .favourites {
            state.gifItems.removeAll { !state.gifFavouriteIDs.contains($0.id) }
        }
    }
    
    private func showGifs() {
        applyGifSearch()
        loadGifCategories()
    }
    
    /// Without an answer the buttons are left out, and the next opening asks again. The user's chats open without asking.
    private func loadGifCategories() {
        guard let provider = state.gifProvider, state.gifSource != .chats, state.gifCategories.isEmpty, gifCategoriesTask == nil else { return }
        gifCategoriesTask = Task { [weak self] in
            let result = await provider.categories()
            guard let self, !Task.isCancelled else { return }
            gifCategoriesTask = nil
            if case .success(let categories) = result {
                state.gifCategories = categories
            }
        }
    }
    
    private func selectGifSource(_ source: GifPanelSource) {
        let wasInChats = state.gifSource == .chats
        gifSearchTask?.cancel()
        if case .search = source {
            state.gifSource = source
        } else {
            gifBrowseSource = source
            state.searchText = ""
            rebuildStickerSections()
            state.gifSource = source
        }
        loadGifs(reset: true)
        if wasInChats {
            loadGifCategories()
        }
    }
    
    private func applyGifSearch() {
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = query.isEmpty ? gifBrowseSource : .search(query)
        guard source != state.gifSource || state.gifItems.isEmpty && state.chatGifs.isEmpty || state.gifContent == .failed else { return }
        state.gifSource = source
        loadGifs(reset: true)
    }
    
    private func loadMoreGifs() {
        guard state.gifContent == .loaded, state.gifHasNextPage, gifTask == nil else { return }
        loadGifs(reset: false)
    }
    
    private func loadGifs(reset: Bool) {
        guard let provider = state.gifProvider else { return }
        
        gifTask?.cancel()
        let source = state.gifSource
        let page = reset ? 1 : state.gifPage + 1
        if reset {
            state.gifContent = .loading
            state.gifItems = []
            state.chatGifs = []
            state.gifHasNextPage = false
        }
        guard source != .chats else {
            loadChatGifs(reset: reset)
            return
        }
        
        gifTask = Task { [weak self] in
            guard let self else { return }
            let result = await fetchGifs(source, page: page, from: provider)
            guard !Task.isCancelled else { return }
            gifTask = nil
            
            switch result {
            case .success(let gifPage):
                state.gifItems = reset ? gifPage.items : state.gifItems + gifPage.items
                state.gifPage = gifPage.page
                // A page without a GIF to show ends the list, because nothing new comes on screen that could ask for the next page.
                state.gifHasNextPage = gifPage.hasNext && !gifPage.items.isEmpty
                state.gifContent = .loaded
            case .failure(.cancelled):
                break
            case .failure:
                if reset {
                    state.gifContent = .failed
                } else {
                    state.gifHasNextPage = false
                }
            }
        }
    }
    
    private func fetchGifs(_ source: GifPanelSource, page: Int, from provider: GifProvider) async -> Result<GifPage, GifProviderError> {
        switch source {
        case .chats:
            return .failure(.unavailable)
        case .trending:
            return await provider.trending(page: page)
        case .category(let id):
            return await provider.category(id: id, page: page)
        case .search(let query):
            return await provider.search(query, page: page)
        case .recent:
            return await items(ids: stickersAndGifs.recentGifs(provider: provider.id).itemsPublisher.value, from: provider)
        case .favourites:
            return await items(ids: stickersAndGifs.gifFavourites.favouritesPublisher.value.ids(provider: provider.id), from: provider)
        }
    }
    
    /// A message can be deleted or hidden while the section is closed, so what was read then is not shown at the next opening.
    private func dropChatGifs() {
        guard state.gifSource == .chats else { return }
        gifTask?.cancel()
        gifTask = nil
        state.chatGifs = []
    }
    
    private func refreshChatGifs() {
        dropChatGifs()
        if state.presentation != .hidden, state.tab == .gifs {
            applyGifSearch()
        }
    }
    
    private func loadChatGifs(reset: Bool) {
        let chatGifs = stickersAndGifs.chatGifs
        if reset {
            unreadChatGifs = chatGifs.entries
        }
        updateChatGifsMenu()
        
        gifTask = Task { [weak self, unreadChatGifs, shown = state.chatGifs] in
            let page = await chatGifs.page(of: unreadChatGifs, after: shown)
            guard let self, !Task.isCancelled else { return }
            gifTask = nil
            
            self.unreadChatGifs = page.rest
            state.chatGifs += page.gifs
            state.gifHasNextPage = !page.isUnavailable && !page.rest.isEmpty
            state.gifContent = page.isUnavailable && state.chatGifs.isEmpty ? .failed : .loaded
            updateChatGifsMenu()
        }
    }
    
    private func updateChatGifsMenu() {
        state.hiddenChatsCount = stickersAndGifs.chatGifs.hiddenRoomsCount
        state.canClearChatGifs = !stickersAndGifs.chatGifs.entries.isEmpty
    }
    
    private func confirmClearChatGifs() {
        state.bindings.alertInfo = AlertInfo(id: .clearChatGifs,
                                             title: UntranslatedL10n.guaGifsChatsClearTitle,
                                             message: UntranslatedL10n.guaGifsChatsClearMessage,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionClear, role: .destructive) { [weak self] in
                                                 self?.stickersAndGifs.chatGifs.clear()
                                                 self?.loadGifs(reset: true)
                                             })
    }
    
    private func items(ids: [String], from provider: GifProvider) async -> Result<GifPage, GifProviderError> {
        await provider.items(ids: ids).map { GifPage(items: $0, page: 1, hasNext: false) }
    }
    
    private func toggleFavourite(_ item: GifItem) async {
        guard let provider = state.gifProvider else { return }
        let favourites = stickersAndGifs.gifFavourites
        let result = if state.gifFavouriteIDs.contains(item.id) {
            await favourites.unfavourite(id: item.id, provider: provider.id)
        } else {
            await favourites.favourite(id: item.id, provider: provider.id)
        }
        if case .failure = result {
            showLibraryError(L10n.errorUnknown)
        }
    }
    
    private func sendGif() async {
        guard let provider = state.gifProvider, var preview = state.bindings.gifPreview, !preview.isSending else { return }
        preview.isSending = true
        state.bindings.gifPreview = preview
        
        let caption = preview.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let replyEventID = composerMode.replyEventID
        let result = await send(preview.content, from: provider, caption: caption.isEmpty ? nil : caption, inReplyToEventID: replyEventID)
        
        switch result {
        case .success:
            if case .item(let item) = preview.content {
                stickersAndGifs.recentGifs(provider: provider.id).add(item.id)
            }
            if replyEventID != nil {
                actionsSubject.send(.didSendReply)
            }
            state.bindings.gifPreview = nil
        case .failure:
            let alertInfo = AlertInfo(id: ExpressionPanelAlert.gifSendFailed, title: UntranslatedL10n.guaGifSendError)
            // The user may have closed the preview while the GIF was being sent.
            if state.bindings.gifPreview == nil {
                state.bindings.alertInfo = alertInfo
            } else {
                state.bindings.gifPreview?.isSending = false
                state.bindings.gifPreviewAlertInfo = alertInfo
            }
        }
    }
    
    private func send(_ content: GifPreview.Content, from provider: GifProvider, caption: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError> {
        switch content {
        case .item(let item):
            return await gifSender.send(item, from: provider, caption: caption, inReplyToEventID: inReplyToEventID)
        case .chatGif(let gif):
            guard let mediaProvider = context.mediaProvider, await stickersAndGifs.chatGifs.isStillThere(gif) else {
                return .failure(.downloadFailed(.unavailable))
            }
            return await gifSender.send(gif, through: mediaProvider, caption: caption, inReplyToEventID: inReplyToEventID)
        }
    }
    
    /// Not an alert of the panel, which can be closed while the edit waits for a sync.
    private func showLibraryError(_ title: String) {
        userIndicatorController.submitIndicator(UserIndicator(type: .toast, title: title, icon: \.close))
    }
    
    private var sendFailedAlert: AlertInfo<ExpressionPanelAlert> {
        AlertInfo(id: .stickerSendFailed, title: UntranslatedL10n.guaStickerSendError)
    }
}

private extension ExpressionPanelViewAction {
    var needsGifs: Bool {
        switch self {
        case .selectTab(let tab):
            tab == .gifs
        case .selectGifProvider, .selectGifSource, .loadMoreGifs, .retryGifs, .openGif, .toggleGifFavourite, .sendGif,
             .openChatGif, .hideGifsFromChat, .showHiddenChatsGifs, .clearChatGifs:
            true
        case .setPresentation, .keyboardHeightChanged, .updateSearch, .sendSticker, .favouriteSticker, .unfavouriteSticker,
             .removeRecentSticker, .deleteSticker, .saveSticker, .createSticker, .pickedPhoto:
            false
        }
    }
}

/// What the open timeline knows of the event a sticker replies to.
enum LoadedReplyTarget: Equatable {
    case notLoaded
    case loaded(threadRootEventID: String?)
    
    init(eventID: String, in timelineItems: [RoomTimelineItemProtocol]) {
        let item = timelineItems.lazy
            .compactMap { $0 as? EventBasedTimelineItemProtocol }
            .first { $0.id.eventID == eventID }
        self = item.map { .loaded(threadRootEventID: $0.properties.threadRootEventID) } ?? .notLoaded
    }
}
