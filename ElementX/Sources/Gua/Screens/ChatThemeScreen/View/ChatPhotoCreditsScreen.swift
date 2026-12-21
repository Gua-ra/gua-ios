//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import Flow
import SwiftUI

struct ChatPhotoCreditsScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        Form {
            Section {
                ForEach(ChatArtwork.artworks(in: .photos)) { photo in
                    ListRow(kind: .custom { row(for: photo) })
                }
            } header: {
                Text(UntranslatedL10n.guaChatThemePhotoChanges)
                    .compoundListSectionFooter()
                    .textCase(.none)
                    .accessibilityRemoveTraits(.isHeader)
            }
        }
        .compoundList()
        .navigationTitle(UntranslatedL10n.guaChatThemePhotoCredits)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.actionDone) {
                    dismiss()
                }
            }
        }
    }
    
    private func row(for photo: ChatArtwork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if photo.hasDarkFile {
                Text(photo.name)
                    .font(.compound.bodyLG)
                    .foregroundStyle(.compound.textPrimary)
                file(of: photo, in: .light, title: UntranslatedL10n.guaChatBackgroundPreviewLight)
                file(of: photo, in: .dark, title: UntranslatedL10n.guaChatBackgroundPreviewDark)
            } else {
                file(of: photo, in: colorScheme, title: photo.name)
            }
        }
        .padding(ListRowPadding.insets)
        .alignmentGuide(.listRowSeparatorLeading) { [inset = ListRowPadding.horizontal] _ in inset }
    }
    
    @ViewBuilder
    private func file(of photo: ChatArtwork, in colorScheme: ColorScheme, title: String) -> some View {
        if let credit = photo.credit(for: colorScheme) {
            let label = photo.hasDarkFile ? "\(photo.name), \(title)" : title
            
            HStack(alignment: .top, spacing: ListRowPadding.labelIconSpacing) {
                ChatBackgroundView(background: .art(photo), mediaProvider: nil)
                    .environment(\.colorScheme, colorScheme)
                    .frame(width: 36, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(photo.hasDarkFile ? .compound.bodyMD : .compound.bodyLG)
                            .foregroundStyle(.compound.textPrimary)
                        Text(credit.label)
                            .font(.compound.bodySM)
                            .foregroundStyle(.compound.textSecondary)
                    }
                    // Otherwise the credit truncates at large text sizes.
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    
                    HFlow(horizontalAlignment: .leading, verticalAlignment: .top, horizontalSpacing: 16, verticalSpacing: 0) {
                        link(credit.licence.name, of: label, to: credit.licence.deedURL)
                        
                        if let sourceURL = credit.sourceURL {
                            link(UntranslatedL10n.guaChatThemePhotoSource, of: label, to: sourceURL)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    
    /// Has its own button style, without which one tap on the row would open all of its links.
    private func link(_ title: String, of photo: String, to url: URL) -> some View {
        Button {
            openURL(url)
        } label: {
            Text(title)
                .padding(.vertical, 8)
        }
        .buttonStyle(ChatPhotoCreditLinkStyle())
        .accessibilityLabel("\(photo), \(title)")
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
    }
}

/// The photo credits' link style, shared with Android and the web.
private struct ChatPhotoCreditLinkStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    
    /// Compound's pressed text link.
    private var pressedOpacity: Double {
        colorScheme == .light ? 0.3 : 0.6
    }
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.compound.bodyMD)
            .underline()
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.compound.textLinkExternal.opacity(configuration.isPressed ? pressedOpacity : 1))
            .contentShape(Rectangle())
    }
}

struct ChatPhotoCreditLine: View {
    let credit: ChatArtwork.Credit
    let action: () -> Void
    
    var body: some View {
        Button(credit.labelWithLicence, action: action)
            .buttonStyle(.compound(.textLink, size: .small))
    }
}

struct ChatThemeSectionHeader: View {
    let section: ChatThemeGallerySection.Kind
    let onPhotoCredits: () -> Void
    
    var body: some View {
        HStack(spacing: 8) {
            Text(section.title)
            
            Spacer()
            
            if section == .photos {
                Button(UntranslatedL10n.guaChatThemePhotoCredits, action: onPhotoCredits)
                    .buttonStyle(.compound(.textLink, size: .small))
            }
        }
        .compoundListSectionHeader()
    }
}

extension View {
    func chatPhotoCreditsSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            ElementNavigationStack {
                ChatPhotoCreditsScreen()
            }
        }
    }
}

struct ChatPhotoCreditsScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        ElementNavigationStack {
            ChatPhotoCreditsScreen()
        }
        .previewDisplayName("Light")
        
        ElementNavigationStack {
            ChatPhotoCreditsScreen()
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .previewDisplayName("Dark")
    }
}
