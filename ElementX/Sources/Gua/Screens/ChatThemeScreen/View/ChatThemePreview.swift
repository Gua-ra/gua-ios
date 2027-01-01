//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ChatThemePreview: View {
    @Bindable var context: ChatThemeScreenViewModel.Context
    let draft: ChatThemePreviewDraft
    let saveTitle: String
    
    @Environment(\.colorScheme) private var colorScheme
    
    @State private var composer = ChatWallpaperComposer()
    @State private var isPhotoCreditsPresented = false
    
    private var previewColorScheme: ColorScheme {
        draft.previewColorScheme ?? colorScheme
    }
    
    var body: some View {
        ElementNavigationStack {
            ZStack(alignment: .bottom) {
                ChatThemeSampleMessages(theme: draft.shownTheme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background {
                        ChatBackgroundView(background: draft.shownTheme.wallpaper, mediaProvider: context.mediaProvider)
                            .environment(\.chatWallpaperComposer, composer)
                            // Overrides the inherited value because this preview is presented above the call overlay.
                            .environment(\.isChatHiddenByOverlay, false)
                            .environment(\.loadsBothChatPhotoFiles, true)
                            .ignoresSafeArea(edges: [.horizontal, .bottom])
                    }
                    .environment(\.colorScheme, previewColorScheme)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(UntranslatedL10n.guaChatBackgroundPreviewA11y)
                    .accessibilityValue(draft.shownTheme.displayName(in: previewColorScheme))
                
                ChatThemePreviewControls(previewColorScheme: previewColorScheme,
                                         saveTitle: saveTitle,
                                         canSave: context.viewState.canSave(draft),
                                         onPreviewColorScheme: { context.send(viewAction: .setPreviewColorScheme($0)) },
                                         onSave: { context.send(viewAction: .savePreview) },
                                         extra: { photoCredit })
                    .reportsChatWallpaperComposerTop(to: composer)
            }
            .navigationTitle(context.viewState.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.actionCancel) {
                        context.send(viewAction: .cancelPreview)
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .chatPhotoCreditsSheet(isPresented: $isPhotoCreditsPresented)
        }
        .alert(item: $context.alertInfo)
    }
    
    @ViewBuilder
    private var photoCredit: some View {
        if let credit = draft.photoCredit(appColorScheme: colorScheme) {
            ChatPhotoCreditLine(credit: credit) {
                isPhotoCreditsPresented = true
            }
        }
    }
}

struct ChatThemePreviewControls<Extra: View>: View {
    let previewColorScheme: ColorScheme
    let saveTitle: String
    let canSave: Bool
    let onPreviewColorScheme: (ColorScheme) -> Void
    let onSave: () -> Void
    @ViewBuilder var extra: Extra
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // If the options do not fit, they scroll within two thirds of the available height to keep the preview visible.
            ViewThatFits(in: .vertical) {
                options
                
                OfferedHeightShare(share: 2 / 3) {
                    ScrollView {
                        options
                    }
                    .scrollIndicatorsFlash(onAppear: true)
                }
            }
            
            Button(saveTitle, action: onSave)
                .buttonStyle(.compound(.primary))
                .disabled(!canSave)
        }
        .padding(16)
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
    }
    
    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(UntranslatedL10n.guaChatBackgroundPreviewA11y, selection: Binding { previewColorScheme } set: { onPreviewColorScheme($0) }) {
                    Text(UntranslatedL10n.guaChatBackgroundPreviewLight).tag(ColorScheme.light)
                    Text(UntranslatedL10n.guaChatBackgroundPreviewDark).tag(ColorScheme.dark)
                }
                .pickerStyle(.segmented)
                
                // `accessibilityHint` has no effect on a segmented picker.
                // SwiftUI applies it to the UISegmentedControl, which is not an accessibility element.
                Text(UntranslatedL10n.guaChatBackgroundPreviewAppearanceNote)
                    .font(.compound.bodySM)
                    .chatThemeSecondaryText()
            }
            
            extra
        }
    }
}

private struct OfferedHeightShare: Layout {
    let share: CGFloat
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: proposal.height.map { $0 * share })) ?? .zero
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct ChatThemePreview_Previews: PreviewProvider, TestablePreview {
    static let viewModel = ChatThemeScreen_Previews.makeViewModel(theme: .stock)
    
    static var previews: some View {
        ChatThemePreview(context: viewModel.context,
                         draft: .init(theme: .init(wallpaper: .preset(.dawn), bubble: .blue),
                                      shownTheme: .init(wallpaper: .preset(.dawn), bubble: .blue),
                                      previewColorScheme: .light),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Light")
        
        ChatThemePreview(context: viewModel.context,
                         draft: .init(theme: .init(wallpaper: .preset(.forest), bubble: .green),
                                      shownTheme: .init(wallpaper: .preset(.forest), bubble: .green),
                                      previewColorScheme: .dark),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetDefault)
            .previewDisplayName("Dark")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.palmCoast, previewColorScheme: .light),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Static artwork")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.palmCoast, previewColorScheme: .dark),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Static artwork dark")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.glassDrops, previewColorScheme: .dark),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Live artwork dark")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.photoPeytoLake, previewColorScheme: .light),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Photo")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.photoPeytoLake, previewColorScheme: .dark),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Photo dark")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.photoLencoisLagoon, previewColorScheme: .light),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Two-file photo")
        
        ChatThemePreview(context: viewModel.context,
                         draft: artworkDraft(.photoLencoisLagoon, previewColorScheme: .dark),
                         saveTitle: UntranslatedL10n.guaChatThemeActionSetTheme)
            .previewDisplayName("Two-file photo dark")
    }
    
    static func artworkDraft(_ artwork: ChatArtwork, previewColorScheme: ColorScheme) -> ChatThemePreviewDraft {
        let theme = ChatTheme(wallpaper: .art(artwork), bubbles: artwork.bubbles)
        return ChatThemePreviewDraft(theme: theme, shownTheme: theme, previewColorScheme: previewColorScheme)
    }
}
