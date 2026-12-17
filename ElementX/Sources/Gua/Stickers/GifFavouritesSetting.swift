//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

final class GifFavouritesSetting {
    private let setting: AccountDataSetting<GifFavourites>
    
    var favouritesPublisher: CurrentValuePublisher<GifFavourites, Never> {
        setting.valuePublisher
    }
    
    init(clientProxy: ClientProxyProtocol,
         cache: AccountDataCacheProtocol,
         echoTimeout: TimeInterval = 30,
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        setting = AccountDataSetting(accountDataType: GifFavourites.accountDataType,
                                     clientProxy: clientProxy,
                                     cache: cache,
                                     decode: GifFavourites.init(contentJSON:),
                                     encode: \.contentJSON,
                                     echoTimeout: echoTimeout,
                                     syncThrottle: syncThrottle)
    }
    
    func start() {
        setting.start()
    }
    
    func refresh(afterSync: Bool = false) async {
        await setting.refresh(syncDate: afterSync ? .now : nil)
    }
    
    func favourite(id: String, provider: String) async -> Result<Void, ClientProxyError> {
        await update { $0.favourite(id: id, provider: provider) }
    }
    
    func unfavourite(id: String, provider: String) async -> Result<Void, ClientProxyError> {
        await update { $0.unfavourite(id: id, provider: provider) }
    }
    
    private func update(_ change: (inout GifFavourites) -> Void) async -> Result<Void, ClientProxyError> {
        switch await setting.latestValue() {
        case .success(var favourites):
            change(&favourites)
            return await setting.set(favourites)
        case .failure(let error):
            return .failure(error)
        }
    }
}
