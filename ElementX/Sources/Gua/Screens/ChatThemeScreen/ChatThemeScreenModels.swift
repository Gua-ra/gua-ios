//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct ChatBackgroundPhotoDraft: Equatable, Identifiable {
    let id = UUID()
    let upload: ChatBackgroundPhotoUpload
    let image: UIImage
    var dim = ChatBackground.Photo.defaultDim
    var alignX = ChatBackground.Photo.defaultAlign
    var alignY = ChatBackground.Photo.defaultAlign
    var previewColorScheme: ColorScheme?
    
    static func == (lhs: ChatBackgroundPhotoDraft, rhs: ChatBackgroundPhotoDraft) -> Bool {
        lhs.id == rhs.id && lhs.dim == rhs.dim && lhs.alignX == rhs.alignX && lhs.alignY == rhs.alignY && lhs.previewColorScheme == rhs.previewColorScheme
    }
}

struct ChatThemePreviewDraft: Equatable, Identifiable {
    let id = UUID()
    let theme: ChatTheme
    /// Differs from `theme` when `.stock` resets a chat to the inherited default theme.
    let shownTheme: ChatTheme
    var isPickerChoice = false
    var previewColorScheme: ColorScheme?
    
    var edit: ChatThemeEdit {
        if isPickerChoice {
            return .wallpaper(theme.wallpaper)
        }
        return theme.isStock ? .remove : .theme(theme)
    }
}

struct ChatThemeScreenViewState: BindableState {
    enum Mode {
        case chat
        case defaultTheme
    }
    
    let mode: Mode
    var current: ChatTheme
    var defaultTheme: ChatTheme
    var canChange: Bool
    var isPhotoHidden: Bool
    var isCurrentUnderstood = true
    var hasOwnContent = false
    var isDefaultPhoto = false
    var bindings = ChatThemeScreenViewStateBindings()
    
    let sections = ChatThemeGallerySection.all
    
    var firstTileTheme: ChatTheme {
        mode == .chat ? defaultTheme : .stock
    }
    
    var firstTileName: String {
        mode == .chat ? UntranslatedL10n.guaChatBackgroundValueDefault : UntranslatedL10n.guaChatThemeClassic
    }
    
    /// Starting point for edits. A chat without a room theme starts from the default theme, excluding its private photo.
    var baseTheme: ChatTheme {
        guard mode == .chat, current.isStock, !hasOwnContent else { return current }
        let isPhoto = isDefaultPhoto || defaultTheme.wallpaper.photo != nil
        return ChatTheme(wallpaper: isPhoto ? .none : defaultTheme.wallpaper, bubbles: defaultTheme.bubbles)
    }
    
    var shownWallpaper: ChatBackground {
        isPhotoHidden && baseTheme.wallpaper.photo != nil ? .none : baseTheme.wallpaper
    }
    
    var photoCredit: ChatArtwork.Credit? {
        shownWallpaper.artwork?.credit
    }
    
    /// `.stock` resets a chat to the inherited default theme, which is previewed instead.
    func shownTheme(saving theme: ChatTheme) -> ChatTheme {
        if theme.isStock {
            return firstTileTheme
        }
        return isPhotoHidden && theme.wallpaper.photo != nil ? ChatTheme(wallpaper: .none, bubbles: theme.bubbles) : theme
    }
    
    var setThemeTitle: String {
        mode == .chat ? UntranslatedL10n.guaChatThemeActionSetTheme : UntranslatedL10n.guaChatThemeActionSetDefault
    }
    
    var note: String {
        mode == .chat ? UntranslatedL10n.guaChatThemeSharedNote : UntranslatedL10n.guaChatThemeDefaultNote
    }
    
    /// Applies only to default photos uploaded by earlier app versions. Current versions store them locally.
    var uploadedPhotoNote: String? {
        guard mode == .defaultTheme, current.wallpaper.photo?.url.hasPrefix("mxc://") == true else { return nil }
        return UntranslatedL10n.guaChatThemeDefaultPhotoUploadedNote
    }
    
    var photoNote: String {
        mode == .chat ? UntranslatedL10n.guaChatBackgroundPhotoNote : UntranslatedL10n.guaChatThemeDefaultPhotoLocalNote
    }
    
    var photoPrivacyNote: String? {
        mode == .chat ? UntranslatedL10n.guaChatBackgroundPhotoPrivacyNote : nil
    }
    
    func isSelected(_ tile: ChatTheme) -> Bool {
        tile == current
    }
    
    func canSave(_ theme: ChatTheme) -> Bool {
        canChange && theme != current
    }
    
    func canSavePickerChoice(_ theme: ChatTheme) -> Bool {
        canSave(theme) && theme != baseTheme
    }
    
    func canSave(_ draft: ChatThemePreviewDraft) -> Bool {
        // Unsupported content can decode to the selected theme. Saving still replaces the stored content.
        if canChange, !isCurrentUnderstood {
            return true
        }
        return draft.isPickerChoice ? canSavePickerChoice(draft.theme) : canSave(draft.theme)
    }
}

struct ChatThemeScreenViewStateBindings {
    var themePreview: ChatThemePreviewDraft?
    var bubbleChoice: ChatBubblePair?
    var isWallpaperPickerPresented = false
    var wallpaperPreview: ChatThemePreviewDraft?
    var photoDraft: ChatBackgroundPhotoDraft?
    var alertInfo: AlertInfo<ChatThemeScreenAlertType>?
}

extension ChatThemeScreenViewStateBindings {
    var isScreenTopmost: Bool {
        themePreview == nil && bubbleChoice == nil && !isWallpaperPickerPresented
    }
    
    var isWallpaperPickerTopmost: Bool {
        wallpaperPreview == nil && photoDraft == nil
    }
}

enum ChatThemeScreenAlertType: Hashable {
    case failed
    case photoTooLarge
}

enum ChatThemeScreenViewAction {
    case selectTheme(ChatTheme)
    case selectFirstTile
    case presentBubblePicker
    case chooseBubble(ChatBubbleColor)
    case setBubble
    case presentWallpaperPicker
    case selectWallpaper(ChatBackground)
    case photoPicked(load: () async -> Data?)
    case setPhotoDim(Double)
    case movePhoto(alignX: Double, alignY: Double)
    case discardPhoto
    case setPhoto
    case setPreviewColorScheme(ColorScheme)
    case cancelPreview
    case savePreview
}
