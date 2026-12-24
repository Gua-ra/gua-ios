//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Compound
import SwiftUI

/// The name of the section, with what can be undone in it.
struct ChatGifsHeader: View {
    let context: ExpressionPanelViewModelType.Context
    
    var body: some View {
        HStack(spacing: 8) {
            Text(UntranslatedL10n.guaGifsChats)
                .font(.compound.bodySMSemibold)
                .foregroundStyle(.compound.textSecondary)
                .accessibilityAddTraits(.isHeader)
            
            Spacer()
            
            if context.viewState.hiddenChatsCount > 0 || context.viewState.canClearChatGifs {
                menu
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
    }
    
    private var menu: some View {
        Menu {
            if context.viewState.hiddenChatsCount > 0 {
                Section(UntranslatedL10n.guaGifsChatsHidden(context.viewState.hiddenChatsCount)) {
                    Button { context.send(viewAction: .showHiddenChatsGifs) } label: {
                        Label(UntranslatedL10n.guaGifsChatsShowAgain, icon: \.visibilityOn)
                    }
                }
            }
            if context.viewState.canClearChatGifs {
                Button(role: .destructive) { context.send(viewAction: .clearChatGifs) } label: {
                    Label(L10n.actionClear, icon: \.delete)
                }
            }
        } label: {
            CompoundIcon(\.overflowHorizontal, size: .medium, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(UntranslatedL10n.guaActionMore)
    }
}

struct ChatGifTile: View {
    let gif: ChatGif
    let context: ExpressionPanelViewModelType.Context
    
    var body: some View {
        ContentScanningView(contentScannerService: context.contentScannerService, mediaSource: gif.imageInfo.source) {
            Button {
                context.send(viewAction: .openChatGif(gif))
            } label: {
                ChatGifImage(gif: gif, mediaProvider: context.mediaProvider)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .contextMenu {
                hideButton
            }
            .accessibilityLabel(gif.accessibilityLabel)
            .accessibilityActions {
                hideButton
            }
        } scanningContent: {
            placeholder
        } unsafeContent: { _ in
            placeholder
        }
    }
    
    private var hideButton: some View {
        Button { context.send(viewAction: .hideGifsFromChat(gif)) } label: {
            Label(UntranslatedL10n.guaGifsChatsHide, icon: \.visibilityOff)
        }
    }
    
    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.compound.bgSubtlePrimary)
            .aspectRatio(gif.aspectRatio, contentMode: .fit)
    }
}

/// Loaded like the media in a chat: signed in, decrypted on the device and never from a GIF provider.
struct ChatGifImage: View {
    let gif: ChatGif
    let mediaProvider: MediaProviderProtocol?
    
    var body: some View {
        LoadableImage(mediaSource: gif.imageInfo.source, isAnimated: true, mediaProvider: mediaProvider) {
            Color.compound.bgSubtlePrimary
        }
        .aspectRatio(gif.aspectRatio, contentMode: .fit)
    }
}

extension ChatGif {
    var accessibilityLabel: String {
        roomName.map { UntranslatedL10n.guaGifsChatsA11y($0) } ?? L10n.commonGif
    }
    
    /// Without it the picture keeps its own shape.
    fileprivate var aspectRatio: CGFloat? {
        guard let width = entry.width, let height = entry.height, width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }
}
