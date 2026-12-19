//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

enum StickerLibraryUpdateError: Error {
    case limitReached
    case writeFailed(ClientProxyError)
    
    var message: String {
        switch self {
        case .limitReached: UntranslatedL10n.guaStickerLimitError(StickerLibrary.maxImages)
        case .writeFailed: L10n.errorUnknown
        }
    }
}

final class StickerLibrarySetting {
    private let setting: AccountDataSetting<StickerLibrary>
    
    var libraryPublisher: CurrentValuePublisher<StickerLibrary, Never> {
        setting.valuePublisher
    }
    
    init(clientProxy: ClientProxyProtocol,
         cache: AccountDataCacheProtocol,
         echoTimeout: TimeInterval = 30,
         syncTimeout: DispatchQueue.SchedulerTimeType.Stride = .seconds(10),
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        setting = AccountDataSetting(accountDataType: StickerLibrary.accountDataType,
                                     clientProxy: clientProxy,
                                     cache: cache,
                                     decode: StickerLibrary.init(contentJSON:),
                                     encode: \.contentJSON,
                                     echoTimeout: echoTimeout,
                                     syncTimeout: syncTimeout,
                                     syncThrottle: syncThrottle)
    }
    
    func start() {
        setting.start()
    }
    
    func refresh(afterSync: Bool = false) async {
        await setting.refresh(syncDate: afterSync ? .now : nil)
    }
    
    func add(_ image: StickerImage, now: Date = .now) async -> Result<StickerPackItem, StickerLibraryUpdateError> {
        var item: StickerPackItem?
        let result = await setting.update { library in
            // The library just read can already hold a sticker the caller still offered to save.
            item = library.images.first { $0.image.url == image.url }
            guard item == nil else { return false }
            item = try? library.add(image, now: Int64(now.timeIntervalSince1970 * 1000))
            return item != nil
        }
        switch result {
        case .success:
            return item.map(Result.success) ?? .failure(.limitReached)
        case .failure(let error):
            return .failure(.writeFailed(error))
        }
    }
    
    func favourite(_ image: StickerImage) async -> Result<Void, StickerLibraryUpdateError> {
        await update { $0.favourite(image) }
    }
    
    func unfavourite(url: String) async -> Result<Void, StickerLibraryUpdateError> {
        await update { $0.unfavourite(url: url) }
    }
    
    func delete(shortcode: String) async -> Result<Void, StickerLibraryUpdateError> {
        await update { $0.delete(shortcode: shortcode) }
    }
    
    private func update(_ change: @escaping (inout StickerLibrary) -> Void) async -> Result<Void, StickerLibraryUpdateError> {
        await setting.update {
            change(&$0)
            return true
        }
        .mapError(StickerLibraryUpdateError.writeFailed)
    }
}
