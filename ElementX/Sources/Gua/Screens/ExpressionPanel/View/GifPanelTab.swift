//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Compound
import SwiftUI

struct GifPanelTab: View {
    let context: ExpressionPanelViewModelType.Context
    
    var body: some View {
        VStack(spacing: 0) {
            if context.viewState.gifProviders.count > 1 {
                providerPicker
            }
            
            switch context.viewState.gifContent {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed:
                VStack(spacing: 16) {
                    message(UntranslatedL10n.guaGifsLoadError)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.actionTryAgain) {
                        context.send(viewAction: .retryGifs)
                    }
                    .buttonStyle(.compound(.secondary, size: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded:
                if let provider = context.viewState.gifProvider {
                    results(from: provider)
                }
            }
            
            bottomBar
        }
    }
    
    private var providerPicker: some View {
        Picker(UntranslatedL10n.guaGifsSourceA11y,
               selection: Binding(get: { context.viewState.gifProvider?.id ?? "" }, set: { context.send(viewAction: .selectGifProvider(id: $0)) })) {
            ForEach(context.viewState.gifProviders, id: \.id) { provider in
                Text(provider.info.name).tag(provider.id)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .padding(.bottom, 8)
    }
    
    @ViewBuilder
    private func results(from provider: GifProvider) -> some View {
        if context.viewState.gifItems.isEmpty, case .search(let query) = context.viewState.gifSource {
            message(UntranslatedL10n.guaGifsNoResults(query))
        } else if context.viewState.gifItems.isEmpty, !context.viewState.gifHasNextPage {
            message(UntranslatedL10n.guaGifsNoneFound)
        } else {
            ScrollView {
                GifMasonry(items: context.viewState.gifItems,
                           provider: provider,
                           favouriteIDs: context.viewState.gifFavouriteIDs,
                           hasNextPage: context.viewState.gifHasNextPage) { action in
                    context.send(viewAction: action)
                }
                .padding(.horizontal, 12)
            }
            
            if let attribution = provider.info.attribution {
                attributionView(attribution)
            }
        }
    }
    
    private func attributionView(_ attribution: GifProviderInfo.Attribution) -> some View {
        Group {
            if let url = attribution.url {
                Link(attribution.text, destination: url)
            } else {
                Text(attribution.text)
            }
        }
        .font(.compound.bodyXS)
        .foregroundStyle(.compound.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
    
    private func message(_ text: String) -> some View {
        Text(text)
            .font(.compound.bodyMD)
            .foregroundStyle(.compound.textSecondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var bottomBar: some View {
        ExpressionPanelBottomBar {
            sourceButton(.recent, icon: \.history, label: UntranslatedL10n.guaExpressionRecent)
            sourceButton(.favourites, icon: \.favourite, label: UntranslatedL10n.guaExpressionFavourites)
            sourceButton(.trending, icon: \.chart, label: UntranslatedL10n.guaGifsTrending)
            if let provider = context.viewState.gifProvider {
                ForEach(context.viewState.gifCategories) { category in
                    categoryButton(category, provider: provider)
                }
            }
        }
    }
    
    private func sourceButton(_ source: GifPanelSource, icon: KeyPath<CompoundIcons, Image>, label: String) -> some View {
        Button {
            context.send(viewAction: .selectGifSource(source))
        } label: {
            CompoundIcon(icon, size: .medium, relativeTo: .compound.bodyLG)
                .foregroundStyle(context.viewState.gifSource == source ? .compound.iconAccentPrimary : .compound.iconSecondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(context.viewState.gifSource == source ? .isSelected : [])
    }
    
    private func categoryButton(_ category: GifCategory, provider: GifProvider) -> some View {
        let source = GifPanelSource.category(id: category.id)
        let isSelected = context.viewState.gifSource == source
        return Button {
            context.send(viewAction: .selectGifSource(source))
        } label: {
            HStack(spacing: 6) {
                if let still = category.cover?.preview?.still {
                    GifImage(file: still, provider: provider)
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Text(category.title)
                    .font(.compound.bodySMSemibold)
                    .foregroundStyle(isSelected ? .compound.textActionAccent : .compound.textSecondary)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
        }
        .accessibilityLabel(category.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct GifMasonry: View {
    let items: [GifItem]
    let provider: GifProvider
    let favouriteIDs: Set<String>
    let hasNextPage: Bool
    let send: (ExpressionPanelViewAction) -> Void
    
    var body: some View {
        let columns = Self.columns(of: items)
        HStack(alignment: .top, spacing: 8) {
            ForEach(columns.indices, id: \.self) { index in
                LazyVStack(spacing: 8) {
                    ForEach(columns[index]) { item in
                        tile(item)
                            .onAppear {
                                // The columns are lazy, while a view below them appears at once and only once.
                                if item.id == items.last?.id {
                                    send(.loadMoreGifs)
                                }
                            }
                    }
                }
            }
        }
        .padding(.vertical, 8)
        
        if hasNextPage {
            ProgressView()
                .padding()
        }
    }
    
    static func columns(of items: [GifItem]) -> [[GifItem]] {
        var columns: [[GifItem]] = [[], []]
        var heights: [CGFloat] = [0, 0]
        for item in items {
            let file = item.preview?.animated
            let ratio = CGFloat(file?.height ?? 1) / CGFloat(max(file?.width ?? 1, 1))
            let column = heights[0] <= heights[1] ? 0 : 1
            columns[column].append(item)
            heights[column] += ratio
        }
        return columns
    }
    
    @ViewBuilder
    private func tile(_ item: GifItem) -> some View {
        if let preview = item.preview {
            // Not a button, whose action also runs at the end of a hold.
            GifImage(file: preview.animated, provider: provider)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contentShape(.rect)
                .onTapGesture { send(.openGif(item)) }
                .onLongPressGesture { send(.toggleGifFavourite(item)) }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(item.accessibilityLabel)
                .accessibilityAction(named: favouriteIDs.contains(item.id) ? UntranslatedL10n.guaStickerRemoveFavourite : UntranslatedL10n.guaStickerAddFavourite) {
                    send(.toggleGifFavourite(item))
                }
        }
    }
}

extension GifItem {
    var accessibilityLabel: String {
        "\(L10n.commonGif), \(title.isEmpty ? GifSendChoice.defaultBody : title)"
    }
}
