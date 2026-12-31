//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Compound
import PhotosUI
import SwiftUI

struct ExpressionPanel: View {
    @Bindable var context: ExpressionPanelViewModelType.Context
    /// Overrides the window height in previews and tests.
    var screenHeight: CGFloat?
    
    @State private var dragTranslation: CGFloat = 0
    @State private var shownHeight: CGFloat = 0
    /// Cleared on `keyboardDidHide`, not `keyboardWillHide`, to keep the panel compressible during the dismissal animation.
    @State private var isKeyboardOpen = false
    @State private var pickedPhoto: PhotosPickerItem?
    
    var body: some View {
        VStack(spacing: 0) {
            grabber
            header
            content
        }
        // Compressible while the keyboard is open. A fixed height would push the composer under the navigation bar.
        .frame(minHeight: isKeyboardOpen ? nil : panelHeight, idealHeight: panelHeight, maxHeight: panelHeight, alignment: .top)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if dragTranslation == 0 {
                shownHeight = height
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in setKeyboardOpen(true) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in setKeyboardOpen(false) }
        .background(Color.compound.bgSubtleSecondary.ignoresSafeArea(edges: .bottom))
        .sheet(item: $context.gifPreview) { _ in
            GifPreviewSheet(context: context)
        }
        .sheet(item: $context.stickerEditor) { editor in
            StickerEditorScreen(context: editor.context)
        }
        .photosPicker(isPresented: $context.isPhotoPickerPresented, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                context.send(viewAction: .pickedPhoto(data))
            }
        }
        // The media visibility setting applies to timeline media received from other users, not to the panel.
        .environment(\.shouldAutomaticallyLoadImages, true)
    }
    
    private var heights: ExpressionPanelHeights {
        let window = screenHeight == nil ? Self.window : nil
        return ExpressionPanelHeights(screenHeight: screenHeight ?? window?.bounds.height ?? 800,
                                      keyboardHeight: context.viewState.keyboardHeight,
                                      bottomInset: window?.safeAreaInsets.bottom ?? 0)
    }
    
    private func setKeyboardOpen(_ isOpen: Bool) {
        withElementAnimation { isKeyboardOpen = isOpen }
    }
    
    private var heightBeforeDrag: CGFloat {
        let height = heights.height(for: context.viewState.presentation)
        return isKeyboardOpen ? min(height, shownHeight) : height
    }
    
    private var panelHeight: CGFloat {
        max(160, dragTranslation == 0 ? heights.height(for: context.viewState.presentation) : min(heights.expanded, heightBeforeDrag - dragTranslation))
    }
    
    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
    
    private var grabber: some View {
        Capsule()
            .fill(Color.compound.iconQuaternary)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity, minHeight: 20)
            .contentShape(.rect)
            // The grabber moves during the drag, which would distort a translation measured in its local coordinate space.
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { dragTranslation = $0.translation.height }
                .onEnded { value in
                    dragTranslation = 0
                    settle(afterDragging: value.translation.height)
                })
            .accessibilityHidden(true)
    }
    
    private var header: some View {
        VStack(spacing: 8) {
            if context.viewState.showsGifs {
                Picker(selection: Binding(get: { context.viewState.tab }, set: { context.send(viewAction: .selectTab($0)) })) {
                    Text(L10n.commonGif).tag(ExpressionPanelTab.gifs)
                    Text(UntranslatedL10n.guaExpressionStickersTab).tag(ExpressionPanelTab.stickers)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
            }
            
            if !(context.viewState.tab == .gifs && context.viewState.gifContent == .unavailable) {
                searchField
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
    
    private var searchField: some View {
        HStack(spacing: 8) {
            CompoundIcon(\.search, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
            TextField(context.viewState.searchPlaceholder,
                      text: Binding(get: { context.viewState.searchText }, set: { context.send(viewAction: .updateSearch($0)) }))
                .font(.compound.bodyLG)
                .autocorrectionDisabled()
                .submitLabel(.search)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color.compound.bgCanvasDefault, in: .capsule)
    }
    
    @ViewBuilder
    private var content: some View {
        switch context.viewState.tab {
        case .stickers:
            StickerPanelTab(context: context)
        case .gifs:
            GifPanelTab(context: context)
        }
    }
    
    private func settle(afterDragging translation: CGFloat) {
        let presentation = heights.presentation(afterDragging: context.viewState.presentation, from: heightBeforeDrag, downBy: translation)
        context.send(viewAction: .setPresentation(presentation))
    }
}

struct ExpressionPanelBottomBar<Content: View>: View {
    @ViewBuilder let content: Content
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                content
            }
            .padding(.horizontal, 12)
        }
        .frame(minHeight: 48)
        .background(Color.compound.bgSubtleSecondary)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

struct ExpressionPanel_Previews: PreviewProvider, TestablePreview {
    static let stickersViewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .stickers, withContent: true)
    static let emptyStickersViewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .stickers, withContent: false)
    static let gifsViewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .gifs, withContent: true)
    static let gifErrorViewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .gifs, gifContent: .failed)
    static let gifUnavailableViewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .gifs, gifContent: .unavailable)
    
    static var previews: some View {
        ExpressionPanel(context: stickersViewModel.context, screenHeight: screenHeight)
            .previewDisplayName("Stickers")
        ExpressionPanel(context: stickersViewModel.context, screenHeight: screenHeight)
            .dynamicTypeSize(.xxxLarge)
            .previewDisplayName("Stickers large text")
        ExpressionPanel(context: emptyStickersViewModel.context, screenHeight: screenHeight)
            .previewDisplayName("Stickers empty")
        ExpressionPanel(context: gifsViewModel.context, screenHeight: screenHeight)
            .environment(\.gifPreviewImages, ExpressionPanelPreviewFixtures.gifImages)
            .previewDisplayName("GIF results")
        ExpressionPanel(context: gifErrorViewModel.context, screenHeight: screenHeight)
            .previewDisplayName("GIF error")
        ExpressionPanel(context: gifUnavailableViewModel.context, screenHeight: screenHeight)
            .previewDisplayName("GIF unavailable")
    }
    
    /// Must match the preview device's height in points.
    private static let screenHeight: CGFloat = 667
}
