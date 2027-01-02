//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import PhotosUI
import SwiftUI

struct ChatThemeScreen: View {
    @Bindable var context: ChatThemeScreenViewModel.Context
    
    @Environment(\.colorScheme) private var colorScheme
    
    @State var liveThumbnails = LiveThumbnails()
    
    @State private var isPhotoCreditsPresented = false
    
    private var viewState: ChatThemeScreenViewState {
        context.viewState
    }
    
    var body: some View {
        Form {
            Section {
                ListRow(kind: .custom {
                    HStack(alignment: .top, spacing: 40) {
                        ChatThemeRoundButton(title: UntranslatedL10n.guaChatThemeChatBubble, value: viewState.baseTheme.bubbles.name(in: colorScheme)) {
                            ZStack {
                                viewState.baseTheme.bubbles.outgoingColor
                                CompoundIcon(\.chatSolid)
                                    .foregroundStyle(.compound.iconSecondary)
                            }
                        } action: {
                            context.send(viewAction: .presentBubblePicker)
                        }
                        
                        ChatThemeRoundButton(title: UntranslatedL10n.guaChatThemeWallpaper, value: viewState.baseTheme.wallpaper.displayName) {
                            ChatBackgroundView(background: viewState.shownWallpaper, mediaProvider: context.mediaProvider)
                        } action: {
                            context.send(viewAction: .presentWallpaperPicker)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .disabled(!viewState.canChange)
                    // Without this guide, the row separator aligns with the first button's title.
                    .alignmentGuide(.listRowSeparatorLeading) { [inset = ListRowPadding.horizontal] _ in inset }
                })
                
                ChatPhotoPickerRow(context: context, caption: viewState.choosePhotoCaption)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewState.note)
                    if let uploadedPhotoNote = viewState.uploadedPhotoNote {
                        Text(uploadedPhotoNote)
                    }
                    if !viewState.canChange {
                        Text(UntranslatedL10n.guaChatBackgroundRowNoPermission)
                    }
                }
                // Must precede `compoundListSectionFooter()`, which would otherwise override the colour.
                .chatThemeSecondaryText()
                .compoundListSectionFooter()
            }
            
            ForEach(viewState.sections) { section in
                Section {
                    ListRow(kind: .custom {
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    if section.id == .featured {
                                        ChatThemeTile(theme: viewState.firstTileTheme,
                                                      name: viewState.firstTileName,
                                                      isSelected: viewState.current.isStock,
                                                      mediaProvider: context.mediaProvider) {
                                            context.send(viewAction: .selectFirstTile)
                                        }
                                    }
                                    
                                    ForEach(section.themes, id: \.self) { theme in
                                        ChatThemeTile(theme: theme, name: nil, isSelected: viewState.isSelected(theme), mediaProvider: context.mediaProvider) {
                                            context.send(viewAction: .selectTheme(theme))
                                        }
                                    }
                                }
                                .padding(16)
                                .disabled(!viewState.canChange)
                                .environment(\.liveThumbnails, liveThumbnails)
                            }
                            .scrollIndicators(.hidden)
                            .onAppear {
                                proxy.scrollTo(viewState.current, anchor: .center)
                            }
                        }
                    })
                } header: {
                    ChatThemeSectionHeader(section: section.id) {
                        isPhotoCreditsPresented = true
                    }
                }
            }
        }
        .compoundList()
        .drivesLiveThumbnails(liveThumbnails)
        .navigationTitle(viewState.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $context.alertInfo.presented(if: viewState.bindings.isScreenTopmost))
        .fullScreenCover(item: $context.themePreview) { draft in
            ChatThemePreview(context: context, draft: draft, saveTitle: viewState.setThemeTitle)
        }
        .fullScreenCover(item: $context.photoDraft.presented(if: !viewState.bindings.isWallpaperPickerPresented)) { _ in
            ChatBackgroundPhotoPreview(context: context)
        }
        .sheet(isPresented: isBubblePickerPresented) {
            ChatBubblePicker(context: context)
        }
        .sheet(isPresented: $context.isWallpaperPickerPresented) {
            ChatWallpaperPicker(context: context)
        }
        .chatPhotoCreditsSheet(isPresented: $isPhotoCreditsPresented)
    }
    
    private var isBubblePickerPresented: Binding<Bool> {
        Binding {
            context.bubbleChoice != nil
        } set: { isPresented in
            if !isPresented {
                context.bubbleChoice = nil
            }
        }
    }
}

extension Binding {
    /// The screens presented by this flow share the same alert and photo bindings. Only the topmost screen can present them.
    func presented<Wrapped>(if isTopmost: Bool) -> Binding<Value> where Value == Wrapped? {
        Binding {
            isTopmost ? wrappedValue : nil
        } set: { newValue in
            wrappedValue = newValue
        }
    }
}

struct ChatPhotoPickerRow: View {
    let context: ChatThemeScreenViewModel.Context
    let caption: String?
    
    @State private var isPickerPresented = false
    @State private var pickerItem: PhotosPickerItem?
    
    var body: some View {
        // Compound's navigation link row does not support a custom caption colour.
        ListRow(kind: .custom {
            Button {
                isPickerPresented = true
            } label: {
                HStack(spacing: 8) {
                    ChatPhotoPickerRowLabel(caption: caption)
                        .frame(maxWidth: .infinity)
                    
                    ListRowAccessory.navigationLink
                }
                .frame(maxHeight: .infinity)
                .padding(.trailing, ListRowPadding.horizontal)
                .accessibilityElement(children: .combine)
            }
        })
        .disabled(!context.viewState.canChange)
        .photosPicker(isPresented: $isPickerPresented, selection: $pickerItem, matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            context.send(viewAction: .photoPicked { try? await item.loadTransferable(type: Data.self) })
        }
    }
}

private struct ChatPhotoPickerRowLabel: View {
    let caption: String?
    
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric private var iconSize = Compound.supportsGlass ? CompoundIcon.Size.medium.value : 30
    
    private var iconColor: Color {
        if !isEnabled {
            .compound.iconTertiaryAlpha
        } else if Compound.supportsGlass {
            .compound.iconSecondary
        } else {
            .compound.iconPrimary
        }
    }
    
    var body: some View {
        HStack(alignment: .top, spacing: ListRowPadding.labelIconSpacing) {
            icon
            
            VStack(alignment: .leading, spacing: 2) {
                Text(UntranslatedL10n.guaChatThemeChoosePhoto)
                    .font(.compound.bodyLG)
                    .foregroundStyle(isEnabled ? .compound.textPrimary : .compound.textDisabled)
                
                if let caption {
                    Text(caption)
                        .font(.compound.bodySM)
                        .chatThemeSecondaryText()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, ListRowPadding.horizontal)
        .padding(.vertical, ListRowPadding.vertical)
    }
    
    private var icon: some View {
        CompoundIcon(\.image)
            .foregroundColor(iconColor)
            .frame(width: iconSize, height: iconSize)
            .background(Compound.supportsGlass ? .clear : Color.compound._bgSubtleSecondaryAlpha)
            .clipShape(RoundedRectangle(cornerRadius: Compound.supportsGlass ? 0 : 8))
            .padding(.vertical, Compound.supportsGlass ? -1 : -4) // Don't allow the background to size the row.
            .accessibilityHidden(true)
    }
}

private struct ChatThemeSecondaryTextModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.isEnabled) private var isEnabled
    
    private var color: Color {
        if !isEnabled {
            .compound.textDisabled
        } else if colorScheme == .dark, colorSchemeContrast != .increased {
            CompoundCoreColorTokens.gray1000
        } else {
            .compound.textSecondary
        }
    }
    
    func body(content: Content) -> some View {
        content.foregroundStyle(color)
    }
}

extension View {
    /// `textSecondary` has insufficient contrast in dark mode unless Increase Contrast is enabled.
    func chatThemeSecondaryText() -> some View {
        modifier(ChatThemeSecondaryTextModifier())
    }
}

private struct ChatThemeRoundButton<Content: View>: View {
    let title: String
    let value: String
    @ViewBuilder let content: Content
    let action: () -> Void
    
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric private var size = 64.0
    
    /// Capped to fit two circles side by side on the narrowest iPhone at accessibility text sizes.
    private var diameter: CGFloat {
        min(size, 96)
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                content
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(Color.compound.borderInteractiveSecondary, lineWidth: 1)
                    }
                
                Text(title)
                    .font(.compound.bodySMSemibold)
                    .foregroundStyle(isEnabled ? .compound.textPrimary : .compound.textDisabled)
                    .multilineTextAlignment(.center)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
    }
}

struct ChatThemeTile: View {
    let theme: ChatTheme
    let name: String?
    let isSelected: Bool
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric private var width = 84.0
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                tile
                
                if theme.wallpaper.artwork?.isPhoto == true {
                    Text(theme.wallpaper.displayName)
                        .font(.compound.bodyXSSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .multilineTextAlignment(.center)
                        // LazyHStack takes its height from the first visible tiles, so a one-line name has to reserve the space of two lines.
                        .lineLimit(2, reservesSpace: true)
                        .minimumScaleFactor(0.7)
                        .frame(width: width)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.wallpaper.tileLabel(name: name))
        .accessibilityValue(name == nil ? theme.bubbles.name(in: colorScheme) : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
    
    private var tile: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            sampleBubble(color: ChatIncomingBubble.color(isWhite: isIncomingBubbleWhite), hasShadow: isIncomingBubbleWhite, width: 0.55, alignment: .leading)
            sampleBubble(color: theme.bubbles.outgoingColor, hasShadow: false, width: 0.65, alignment: .trailing)
            Spacer(minLength: 0)
            
            if isLive {
                ChatArtworkLiveBadge()
            }
            
            if let name {
                Text(name)
                    .font(.compound.bodyXSSemibold)
                    .foregroundStyle(.compound.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .legibilityCapsule()
            }
        }
        .padding(8)
        .frame(width: width, height: width * 16 / 9)
        .background {
            ChatBackgroundView(background: theme.wallpaper, mediaProvider: mediaProvider)
        }
        .chatTheme(theme)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? Color.compound.borderInteractivePrimary : Color.compound.borderInteractiveSecondary,
                              lineWidth: isSelected ? 2 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                CompoundIcon(\.checkCircleSolid)
                    .foregroundStyle(.compound.iconAccentPrimary)
                    .background(Circle().fill(Color.compound.bgCanvasDefault))
                    .padding(6)
            }
        }
    }
    
    private var isLive: Bool {
        theme.wallpaper.artwork?.isLive == true
    }
    
    private var isIncomingBubbleWhite: Bool {
        ChatIncomingBubble.isWhite(isOnWallpaper: !theme.wallpaper.isNone, colorScheme: colorScheme)
    }
    
    private func sampleBubble(color: Color, hasShadow: Bool, width fraction: CGFloat, alignment: Alignment) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color)
            .chatIncomingBubbleShadow(isShown: hasShadow)
            .frame(width: (width - 16) * fraction, height: 14)
            .frame(maxWidth: .infinity, alignment: alignment)
    }
}

struct ChatThemePreviewCard: View {
    let theme: ChatTheme
    let mediaProvider: MediaProviderProtocol?
    
    @Environment(\.colorScheme) private var colorScheme
    
    var body: some View {
        ChatThemeSampleMessages(theme: theme)
            .frame(maxWidth: .infinity, minHeight: 220, alignment: .top)
            .background {
                ChatBackgroundView(background: theme.wallpaper, mediaProvider: mediaProvider)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.compound.borderInteractiveSecondary, lineWidth: 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(UntranslatedL10n.guaChatBackgroundPreviewA11y)
            .accessibilityValue(theme.displayName(in: colorScheme))
    }
}

struct ChatThemeSampleMessages: View {
    let isOnBackground: Bool
    let bubbles: ChatBubblePair
    
    @Environment(\.colorScheme) private var colorScheme
    
    init(theme: ChatTheme) {
        self.init(isOnBackground: !theme.wallpaper.isNone, bubbles: theme.bubbles)
    }
    
    init(isOnBackground: Bool, bubbles: ChatBubblePair) {
        self.isOnBackground = isOnBackground
        self.bubbles = bubbles
    }
    
    var body: some View {
        VStack(spacing: 12) {
            Text(UntranslatedL10n.guaChatBackgroundSampleToday)
                .font(.compound.bodySMSemibold)
                .foregroundColor(.compound.textPrimary)
                .legibilityCapsule()
            
            HStack(spacing: 0) {
                bubble(UntranslatedL10n.guaChatBackgroundSampleIncoming, isOutgoing: false)
                Spacer(minLength: 48)
            }
            
            HStack(spacing: 0) {
                Spacer(minLength: 48)
                bubble(UntranslatedL10n.guaChatBackgroundSampleOutgoing, isOutgoing: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .environment(\.chatBackgroundActive, isOnBackground)
    }
    
    private func bubble(_ text: String, isOutgoing: Bool) -> some View {
        let isWhite = !isOutgoing && ChatIncomingBubble.isWhite(isOnWallpaper: isOnBackground, colorScheme: colorScheme)
        return Text(text)
            .font(.compound.bodyLG)
            .foregroundColor(.compound.textPrimary)
            .bubbleBackground(isOutgoing: isOutgoing,
                              color: isOutgoing ? bubbles.outgoingColor : ChatIncomingBubble.color(isWhite: isWhite),
                              hasShadow: isWhite)
    }
}

struct ChatThemeScreen_Previews: PreviewProvider, TestablePreview {
    static let chatViewModel = makeViewModel(theme: .init(wallpaper: .preset(.ocean), bubble: .teal),
                                             defaultTheme: .init(wallpaper: .preset(.aurora), bubble: .green))
    static let followingDefaultViewModel = makeViewModel(theme: .stock, defaultTheme: .init(wallpaper: .preset(.dusk), bubble: .orange))
    static let defaultViewModel = makeViewModel(mode: .defaultTheme, theme: .init(wallpaper: .preset(.night), bubble: .purple))
    static let noPermissionViewModel = makeViewModel(theme: .init(wallpaper: .preset(.sunset), bubble: .pink), canChange: false)
    static let artworkViewModel = makeViewModel(theme: .init(wallpaper: .art(.glassDrops), bubbles: ChatArtwork.glassDrops.bubbles))
    static let photoViewModel = makeViewModel(theme: .init(wallpaper: .art(.photoPeytoLake), bubbles: ChatArtwork.photoPeytoLake.bubbles), canChange: false)
    
    static var previews: some View {
        ElementNavigationStack {
            ChatThemeScreen(context: chatViewModel.context)
        }
        .previewDisplayName("Chat")
        
        ElementNavigationStack {
            ChatThemeScreen(context: followingDefaultViewModel.context)
        }
        .previewDisplayName("Chat following the default")
        
        ElementNavigationStack {
            ChatThemeScreen(context: defaultViewModel.context)
        }
        .previewDisplayName("Default")
        
        ElementNavigationStack {
            ChatThemeScreen(context: noPermissionViewModel.context)
        }
        .previewDisplayName("No permission")
        
        ElementNavigationStack {
            ChatThemeScreen(context: chatViewModel.context)
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .previewDisplayName("Dark")
        
        ElementNavigationStack {
            ChatThemeScreen(context: artworkViewModel.context)
        }
        .previewDisplayName("Artwork")
        
        ElementNavigationStack {
            ChatThemeScreen(context: artworkViewModel.context)
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .previewDisplayName("Artwork dark")
        
        ElementNavigationStack {
            ChatThemeScreen(context: photoViewModel.context)
        }
        .previewDisplayName("Photo")
        
        ElementNavigationStack {
            ChatThemeScreen(context: artworkViewModel.context)
        }
        .frame(height: 2100)
        .previewLayout(.sizeThatFits)
        .previewDisplayName("All sections")
        
        ElementNavigationStack {
            ChatThemeScreen(context: artworkViewModel.context)
        }
        .frame(height: 2100)
        .previewLayout(.sizeThatFits)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .previewDisplayName("All sections dark")
    }
    
    static func makeViewModel(mode: ChatThemeScreenViewState.Mode = .chat,
                              theme: ChatTheme,
                              defaultTheme: ChatTheme = .stock,
                              canChange: Bool = true) -> ChatThemeScreenViewModel {
        let roomProxy = JoinedRoomProxyMock(.init(id: "chat_theme_room", members: [canChange ? .mockMeAdmin : .mockMe, .mockAlice]))
        let service = switch mode {
        case .chat:
            ChatBackgroundServiceMock(.init(theme: theme, defaultTheme: defaultTheme))
        case .defaultTheme:
            ChatBackgroundServiceMock(.init(defaultTheme: theme))
        }
        return ChatThemeScreenViewModel(mode: mode == .chat ? .chat(roomProxy) : .defaultTheme,
                                        clientProxy: ClientProxyMock(.init()),
                                        chatBackgroundService: service,
                                        userIndicatorController: UserIndicatorControllerMock(),
                                        mediaProvider: MediaProviderMock(.init()))
    }
}
