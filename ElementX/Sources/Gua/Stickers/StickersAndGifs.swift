//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

final class StickersAndGifs {
    let library: StickerLibrarySetting
    let gifFavourites: GifFavouritesSetting
    let recentStickers: RecentsStore<StickerImage>
    let glyphCache: StickerGlyphCache
    let packClient: StickerPackClientProtocol
    let gifProviders: GifProvidersProtocol
    let chatGifs: ChatGifs
    
    private let dataDirectory: URL
    private var recentGifStores: [String: RecentsStore<String>] = [:]
    private var flagCancellable: AnyCancellable?
    
    init(clientProxy: ClientProxyProtocol,
         appSettings: AppSettings,
         sessionDirectories: SessionDirectories,
         gifProviders: GifProvidersProtocol? = nil,
         packClient: StickerPackClientProtocol? = nil) {
        let cache = AccountDataCache(directory: sessionDirectories.cacheDirectory)
        library = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
        gifFavourites = GifFavouritesSetting(clientProxy: clientProxy, cache: cache)
        recentStickers = .stickers(directory: sessionDirectories.dataDirectory)
        glyphCache = StickerGlyphCache(directory: sessionDirectories.dataDirectory)
        self.packClient = packClient ?? StickerPackClient(homeserver: { clientProxy.homeserver }, accessToken: { clientProxy.accessToken })
        let gifProviders = gifProviders ?? GifProviders(appSettings: appSettings) { clientProxy.userIDServerName }
        self.gifProviders = gifProviders
        chatGifs = ChatGifs(directory: sessionDirectories.dataDirectory, clientProxy: clientProxy, gifProviders: gifProviders)
        dataDirectory = sessionDirectories.dataDirectory
        
        // Production builds never read the account data until the feature is turned on.
        flagCancellable = appSettings.guaStickersAndGifsEnabledPublisher
            .first { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.library.start()
                self?.gifFavourites.start()
            }
    }
    
    func recentGifs(provider: String) -> RecentsStore<String> {
        if let store = recentGifStores[provider] {
            return store
        }
        let store = RecentsStore.gifs(directory: dataDirectory, provider: provider)
        recentGifStores[provider] = store
        return store
    }
}
