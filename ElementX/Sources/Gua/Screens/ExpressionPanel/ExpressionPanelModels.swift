//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import SwiftUI

enum ExpressionPanelTab: Hashable {
    case gifs
    case stickers
}

enum ExpressionPanelPresentation: Equatable {
    case hidden
    case compact
    case expanded
}

enum ExpressionPanelViewModelAction {
    /// A send from the panel used the composer's reply. The composer's text stays as typed.
    case didSendReply
}

enum ExpressionPanelViewAction {
    case setPresentation(ExpressionPanelPresentation)
    case keyboardHeightChanged(CGFloat)
    case selectTab(ExpressionPanelTab)
    case updateSearch(String)
    
    case sendSticker(StickerPanelItem)
    case favouriteSticker(StickerImage)
    case unfavouriteSticker(url: String)
    case removeRecentSticker(url: String)
    case deleteSticker(shortcode: String)
    case saveSticker(StickerImage)
    case createSticker
    case pickedPhoto(Data)
    
    case selectGifProvider(id: String)
    case selectGifSource(GifPanelSource)
    case loadMoreGifs
    case retryGifs
    case openGif(GifItem)
    case toggleGifFavourite(GifItem)
    case sendGif
    
    case openChatGif(ChatGif)
    case hideGifsFromChat(ChatGif)
    case showHiddenChatsGifs
    case clearChatGifs
}

struct StickerPanelSection: Identifiable, Equatable {
    enum ID: Hashable {
        case recent
        case favourites
        case mine
        case pack(String)
    }
    
    let id: ID
    let title: String
    let iconURL: String?
    let items: [StickerPanelItem]
}

struct StickerPanelItem: Identifiable, Hashable {
    let section: StickerPanelSection.ID
    let image: StickerImage
    let shortcode: String?
    let isFavourite: Bool
    
    var id: String {
        "\(section)|\(shortcode ?? image.url)"
    }
    
    var accessibilityLabel: String {
        "\(L10n.commonSticker), \(image.body ?? shortcode ?? "")"
    }
}

enum GifPanelSource: Hashable {
    /// The user's own chats on this device. No provider is asked for it.
    case chats
    case recent
    case favourites
    case trending
    case category(id: String)
    case search(String)
}

enum GifPanelContent: Equatable {
    case loading
    case loaded
    case failed
}

struct GifPreview: Identifiable {
    enum Content {
        case item(GifItem)
        case chatGif(ChatGif)
    }
    
    let content: Content
    var caption = ""
    var isSending = false
    
    var id: String {
        switch content {
        case .item(let item): item.id
        case .chatGif(let gif): gif.id
        }
    }
}

enum ExpressionPanelAlert: Hashable {
    case stickerSendFailed
    case deleteSticker
    case gifSendFailed
    case clearChatGifs
}

struct ExpressionPanelViewState: BindableState {
    var presentation: ExpressionPanelPresentation = .hidden
    var keyboardHeight: CGFloat?
    var tab: ExpressionPanelTab = .stickers
    var searchText = ""
    
    var stickerSections: [StickerPanelSection] = []
    var sendingStickerIDs: Set<String> = []
    
    var gifProviders: [GifProvider] = []
    /// The one in use. Without it there is no GIF tab.
    var gifProvider: GifProvider?
    var gifCategories: [GifCategory] = []
    var gifSource: GifPanelSource = .trending
    var gifContent: GifPanelContent = .loading
    var gifItems: [GifItem] = []
    var gifPage = 0
    var gifHasNextPage = false
    var gifFavouriteIDs: Set<String> = []
    
    var chatGifs: [ChatGif] = []
    var hiddenChatsCount = 0
    var canClearChatGifs = false
    
    var bindings = ExpressionPanelViewStateBindings()
    
    var showsGifs: Bool {
        gifProvider != nil
    }
    
    var openButtonLabel: String {
        showsGifs ? UntranslatedL10n.guaExpressionOpenA11y : UntranslatedL10n.guaExpressionOpenNoGifsA11y
    }
    
    var searchPlaceholder: String {
        switch tab {
        case .gifs: gifProvider?.info.searchPlaceholder ?? UntranslatedL10n.guaGifsSearchPlaceholder
        case .stickers: UntranslatedL10n.guaStickersSearchPlaceholder
        }
    }
}

struct ExpressionPanelViewStateBindings {
    var alertInfo: AlertInfo<ExpressionPanelAlert>?
    var gifPreview: GifPreview?
    /// The preview's own alert: the panel cannot show one while it presents the preview.
    var gifPreviewAlertInfo: AlertInfo<ExpressionPanelAlert>?
    var isPhotoPickerPresented = false
    var stickerEditor: StickerEditorScreenViewModel?
}
