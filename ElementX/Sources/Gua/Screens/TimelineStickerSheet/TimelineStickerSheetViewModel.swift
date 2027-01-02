//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

typealias TimelineStickerSheetViewModelType = StateStoreViewModelV2<TimelineStickerSheetViewState, TimelineStickerSheetViewAction>

final class TimelineStickerSheetViewModel: TimelineStickerSheetViewModelType, Identifiable {
    private let library: StickerLibrarySetting
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    let id = UUID()
    
    init(image: StickerImage,
         library: StickerLibrarySetting,
         packClient: StickerPackClientProtocol,
         roomProxy: JoinedRoomProxyProtocol,
         mediaProvider: MediaProviderProtocol?,
         userIndicatorController: UserIndicatorControllerProtocol) {
        self.library = library
        self.userIndicatorController = userIndicatorController
        super.init(initialViewState: TimelineStickerSheetViewState(image: image), mediaProvider: mediaProvider)
        
        library.libraryPublisher
            .sink { [weak self] library in
                self?.state.isFavourite = library.isFavourite(url: image.url)
                self?.state.isSaved = library.images.contains { $0.image.url == image.url }
            }
            .store(in: &cancellables)
        
        Task { [weak self] in
            guard case .success(let events) = await packClient.packEvents(roomID: roomProxy.id) else { return }
            let roomName = roomProxy.infoPublisher.value.displayName ?? ""
            self?.state.packName = events
                .map { StickerPack(eventType: $0.eventType, stateKey: $0.stateKey, content: $0.content, roomName: roomName, roomAvatarURL: nil) }
                .first { $0.stickers.contains { $0.image.url == image.url } }?
                .displayName
        }
    }
    
    /// Nil when the sticker's file is encrypted: a saved sticker is only a URL, with no key to open the file again.
    static func image(for item: StickerRoomTimelineItem) -> StickerImage? {
        let info = item.imageInfo
        guard let url = info.source.url?.absoluteString, url.hasPrefix("mxc://"), !info.source.isEncrypted else { return nil }
        
        return StickerImage(url: url,
                            body: item.body.isBlank ? nil : item.body,
                            info: StickerImageInfo(width: info.size.map { Int($0.width) },
                                                   height: info.size.map { Int($0.height) },
                                                   mimetype: info.mimeType,
                                                   size: info.fileSize.flatMap { $0 > 0 ? Int($0) : nil },
                                                   isAnimated: info.isAnimated ? true : nil))
    }
    
    override func process(viewAction: TimelineStickerSheetViewAction) {
        switch viewAction {
        case .save:
            Task {
                if case .failure(let error) = await library.add(state.image) {
                    show(error)
                }
            }
        case .toggleFavourite:
            Task {
                let result = if state.isFavourite {
                    await library.unfavourite(url: state.image.url)
                } else {
                    await library.favourite(state.image)
                }
                if case .failure(let error) = result {
                    show(error)
                }
            }
        }
    }
    
    /// Not an alert of the sheet, which can be closed while the edit waits for a sync.
    private func show(_ error: StickerLibraryUpdateError) {
        userIndicatorController.submitIndicator(UserIndicator(type: .toast, title: error.message, icon: \.close))
    }
}

private extension MediaSourceProxy {
    /// The URL of an encrypted file looks like any other, so only the source's JSON tells whether the keys in its event are needed.
    var isEncrypted: Bool {
        JSONValue(jsonString: underlyingSource.toJson())?.objectValue?["url"] == nil
    }
}
