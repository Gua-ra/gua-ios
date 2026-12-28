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
    private var isChatVisible = true
    /// The composer that appeared last. When the size class changes, a new one appears before the old one is gone.
    private var composerID: UUID?
    /// What Try again sends. A sticker that fails while the alert is up joins the others, so that none is lost.
    private var failedSends: [() -> Void] = []
    
    /// Read again before each upload, as the chat can become encrypted while a sticker waits for its turn or for Try again.
    private var canUploadGlyphs: Bool {
        roomProxy.infoPublisher.value.isKnownToBeUnencrypted
    }
    
    private var stickerReply: StickerReply? {
        composerMode.replyEventID.map { StickerReply(eventID: $0, target: loadedReplyTarget($0)) }
    }
    
    private var packs: [StickerPack] = []
    private var hasLoadedPacks = false
    private var gifBrowseSource: GifPanelSource = .trending
    private var gifTask: Task<Void, Never>?
    private var gifSearchTask: Task<Void, Never>?
    /// Kept apart from the text on screen, so that no GIF provider is asked for what was typed in the sticker search.
    private var otherTabSearchText = ""
    private var gifCategoriesTask: Task<Void, Never>?
    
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
        
        super.init(initialViewState: ExpressionPanelViewState(), mediaProvider: mediaProvider)
        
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
                                        userIndicatorController: userIndicatorController)
    }
    
    override func process(viewAction: ExpressionPanelViewAction) {
        guard state.showsGifs || !viewAction.needsGifs else { return }
        
        switch viewAction {
        case .setPresentation(let presentation):
            setPresentation(presentation)
        case .chatVisibilityChanged(let isVisible, let composerID):
            guard isVisible || composerID == self.composerID else { return }
            self.composerID = composerID
            isChatVisible = isVisible
        case .keyboardHeightChanged(let height):
            state.keyboardHeight = height
        case .selectTab(let tab):
            selectTab(tab)
        case .updateSearch(let text):
            updateSearch(text)
        case .sendSticker(let item):
            send(item.image, tileID: item.id, inReplyTo: stickerReply)
            actionsSubject.send(.didStartSendingSticker)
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
            state.bindings.gifPreview = GifPreview(item: item)
        case .toggleGifFavourite(let item):
            Task { await toggleFavourite(item) }
        case .sendGif:
            Task { await sendGif() }
        }
    }
    
    func process(composerAction: ComposerToolbarViewModelAction) {
        switch composerAction {
        case .composerModeChanged(let mode):
            composerMode = mode
        case .sendStickerGlyphs(let glyphs):
            sendGlyphs(glyphs, inReplyTo: stickerReply)
            actionsSubject.send(.didStartSendingSticker)
        case .sendPastedSticker(let data):
            sendPastedSticker(data, inReplyTo: stickerReply)
            if data != nil {
                actionsSubject.send(.didStartSendingSticker)
            }
        default:
            break
        }
    }
    
    private func sendGlyphs(_ glyphs: [StickerGlyph], inReplyTo reply: StickerReply?) {
        Task {
            for (index, glyph) in glyphs.enumerated() {
                guard canUploadGlyphs else {
                    showSendFailure(retry: nil)
                    return
                }
                guard let image = await uploadedImage(for: glyph), await sendNow(image, inReplyTo: reply) else {
                    showSendFailure { [weak self] in
                        self?.sendGlyphs(Array(glyphs[index...]), inReplyTo: reply)
                    }
                    return
                }
            }
        }
    }
    
    private func sendPastedSticker(_ data: Data?, inReplyTo reply: StickerReply?) {
        Task {
            guard canUploadGlyphs, let file = data.flatMap(StickerGlyph.largestImage(in:)).flatMap(StickerImageEncoder.stickerFile(from:)) else {
                showSendFailure(retry: nil)
                return
            }
            guard case .success(let image) = await stickerSender.upload(file, body: StickerMessageContent.defaultBody) else {
                showSendFailure { [weak self] in
                    self?.sendPastedSticker(data, inReplyTo: reply)
                }
                return
            }
            send(image, tileID: nil, inReplyTo: reply)
        }
    }
    
    private func setPresentation(_ presentation: ExpressionPanelPresentation) {
        state.presentation = presentation
        guard presentation != .hidden else { return }
        
        if !hasLoadedPacks {
            hasLoadedPacks = true
            Task { await loadPacks() }
        }
        stickersAndGifs.gifProviders.retryIfNeeded()
        if state.tab == .gifs {
            showGifs()
        }
    }
    
    private func selectTab(_ tab: ExpressionPanelTab) {
        if tab != state.tab {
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
        
        state.stickerSections = ([recent, favourites, mine] + packSections).filter { !$0.items.isEmpty || $0.id == .recent && state.showsCreateSticker }
    }
    
    static func matches(_ query: String, image: StickerImage, shortcode: String?) -> Bool {
        guard !query.isEmpty else { return true }
        return [image.body, shortcode].compactMap { $0 }.contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
    
    private func loadPacks() async {
        guard case .success(let events) = await stickersAndGifs.packClient.packEvents(roomID: roomProxy.id) else {
            // The next opening of the panel asks again.
            hasLoadedPacks = false
            return
        }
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
    
    private func send(_ image: StickerImage, tileID: String?, inReplyTo reply: StickerReply?) {
        if let tileID {
            guard !state.sendingStickerIDs.contains(tileID) else { return }
            state.sendingStickerIDs.insert(tileID)
        }
        Task {
            let isSent = await sendNow(image, inReplyTo: reply)
            if let tileID {
                state.sendingStickerIDs.remove(tileID)
            }
            if !isSent {
                showSendFailure { [weak self] in
                    self?.send(image, tileID: tileID, inReplyTo: reply)
                }
            }
        }
    }
    
    /// Returns whether the sticker was sent.
    private func sendNow(_ image: StickerImage, inReplyTo reply: StickerReply?) async -> Bool {
        let result: Result<String, StickerSenderError> = switch await stickerRelation(replyingTo: reply) {
        case .success(let relation):
            await stickerSender.send(image.essentials, relation: relation)
        case .failure(let error):
            .failure(error)
        }
        guard case .success = result else { return false }
        
        stickersAndGifs.recentStickers.add(image.essentials)
        // The person can have picked another message to reply to while the sticker was on its way.
        if let reply, composerMode.replyEventID == reply.eventID {
            actionsSubject.send(.didSendReply)
        }
        return true
    }
    
    private func showSendFailure(retry: (() -> Void)?) {
        guard isChatVisible else {
            // An alert would only show when the chat is opened again, long after the sticker.
            userIndicatorController.submitIndicator(UserIndicator(type: .toast, title: UntranslatedL10n.guaStickerSendError, icon: \.close))
            return
        }
        
        // An alert can also go away without a button, together with its composer. What it offered isn't sent with a later sticker.
        if state.bindings.alertInfo?.id != .stickerSendFailed {
            failedSends = []
        }
        if let retry {
            failedSends.append(retry)
        }
        guard !failedSends.isEmpty else {
            state.bindings.alertInfo = AlertInfo(id: .stickerSendFailed, title: UntranslatedL10n.guaStickerSendError)
            return
        }
        state.bindings.alertInfo = AlertInfo(id: .stickerSendFailed,
                                             title: UntranslatedL10n.guaStickerSendError,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel) { [weak self] in
                                                 self?.failedSends = []
                                             },
                                             secondaryButton: .init(title: L10n.actionTryAgain) { [weak self] in
                                                 self?.retryFailedSends()
                                             })
    }
    
    private func retryFailedSends() {
        let sends = failedSends
        failedSends = []
        sends.forEach { $0() }
        actionsSubject.send(.didStartSendingSticker)
    }
    
    /// Carries what a text sent from the same place carries. From the chat, a reply to an event of a thread joins that thread
    /// as a fallback reply; in a thread view, a chosen reply is a real one. A thread root is not in its own thread.
    private func stickerRelation(replyingTo reply: StickerReply?) async -> Result<StickerRelation?, StickerSenderError> {
        guard let reply else {
            return .success(threadRootEventID.map { .thread(rootEventID: $0, latestEventID: latestEventID() ?? $0) })
        }
        if let threadRootEventID {
            return .success(.threadReply(rootEventID: threadRootEventID, eventID: reply.eventID))
        }
        return await threadRoot(of: reply).map { rootEventID in
            rootEventID.map { .thread(rootEventID: $0, latestEventID: reply.eventID) } ?? .reply(eventID: reply.eventID)
        }
    }
    
    /// The timeline is asked first, as the SDK reads no thread from an `m.sticker` event.
    /// A replied-to event that can't be loaded fails the send, as it does for a text reply.
    private func threadRoot(of reply: StickerReply) async -> Result<String?, StickerSenderError> {
        switch reply.target {
        case .loaded(let threadRootEventID):
            return .success(threadRootEventID)
        case .notLoaded:
            return await roomProxy.loadOrFetchEventDetails(for: reply.eventID)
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
    
    private func openEditor(with data: Data?) {
        guard let photo = data.flatMap(StickerEditorScreenViewModel.photo(from:)) else {
            userIndicatorController.submitIndicator(UserIndicator(type: .toast, title: L10n.screenMediaPickerErrorFailedSelection, icon: \.close))
            return
        }
        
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
        let reply = stickerReply
        guard stickersAndGifs.library.libraryPublisher.value.images.count < StickerLibrary.maxImages else {
            return .failure(.limitReached)
        }
        guard case .success(let image) = await stickerSender.upload(file, body: body) else {
            return .failure(.failed)
        }
        
        switch await stickersAndGifs.library.add(image) {
        case .success(let item):
            if send {
                self.send(item.image, tileID: nil, inReplyTo: reply)
                actionsSubject.send(.didStartSendingSticker)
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
    
    /// Without an answer the buttons are left out, and the next opening asks again.
    private func loadGifCategories() {
        guard let provider = state.gifProvider, state.gifCategories.isEmpty, gifCategoriesTask == nil else { return }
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
    }
    
    private func applyGifSearch() {
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = query.isEmpty ? gifBrowseSource : .search(query)
        guard source != state.gifSource || state.gifItems.isEmpty || state.gifContent == .failed else { return }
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
            state.gifHasNextPage = false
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
        let result = await gifSender.send(preview.item, from: provider, caption: caption.isEmpty ? nil : caption, inReplyToEventID: replyEventID)
        
        switch result {
        case .success:
            stickersAndGifs.recentGifs(provider: provider.id).add(preview.item.id)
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
    
    /// Not an alert of the panel, which can be closed while the edit waits for a sync.
    private func showLibraryError(_ title: String) {
        userIndicatorController.submitIndicator(UserIndicator(type: .toast, title: title, icon: \.close))
    }
}

private extension ExpressionPanelViewAction {
    var needsGifs: Bool {
        switch self {
        case .selectTab(let tab):
            tab == .gifs
        case .selectGifProvider, .selectGifSource, .loadMoreGifs, .retryGifs, .openGif, .toggleGifFavourite, .sendGif:
            true
        case .setPresentation, .chatVisibilityChanged, .keyboardHeightChanged, .updateSearch, .sendSticker, .favouriteSticker, .unfavouriteSticker,
             .removeRecentSticker, .deleteSticker, .saveSticker, .createSticker, .pickedPhoto:
            false
        }
    }
}

/// The message a sticker answers, read when the sticker is inserted. Once it is uploaded, the composer can hold another reply
/// and the timeline can have moved to its newest messages, which don't include this one.
private struct StickerReply {
    let eventID: String
    let target: LoadedReplyTarget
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
