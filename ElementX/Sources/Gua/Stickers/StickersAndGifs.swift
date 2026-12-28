//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

final class StickersAndGifs {
    let library: StickerLibrarySetting
    private let pushRules: StickerPushRules
    let gifFavourites: GifFavouritesSetting
    let recentStickers: RecentsStore<StickerImage>
    let glyphCache: StickerGlyphCache
    let packClient: StickerPackClientProtocol
    let gifProviders: GifProvidersProtocol
    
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
        pushRules = StickerPushRules(notificationSettings: clientProxy.notificationSettings)
        gifFavourites = GifFavouritesSetting(clientProxy: clientProxy, cache: cache)
        recentStickers = .stickers(directory: sessionDirectories.dataDirectory)
        glyphCache = StickerGlyphCache(directory: sessionDirectories.dataDirectory)
        self.packClient = packClient ?? StickerPackClient(homeserver: { clientProxy.homeserver }, accessToken: { clientProxy.accessToken })
        self.gifProviders = gifProviders ?? GifProviders(appSettings: appSettings) { clientProxy.userIDServerName }
        dataDirectory = sessionDirectories.dataDirectory
        
        // Production builds never read the account data or touch the push rules until the feature is turned on.
        flagCancellable = appSettings.guaStickersAndGifsEnabledPublisher
            .first { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.library.start()
                self?.pushRules.start()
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
