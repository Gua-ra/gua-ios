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
    
    @State private var noticeCredit: ChatArtwork.Credit?
    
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
        .chatPhotoLicenceNoticeSheet(credit: $noticeCredit)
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
                        if credit.notice != nil {
                            button(credit.licence.name, of: label) { noticeCredit = credit }
                        } else if let deedURL = credit.licence.deedURL {
                            link(credit.licence.name, of: label, to: deedURL)
                        }
                        
                        if let sourceURL = credit.sourceURL {
                            link(UntranslatedL10n.guaChatThemePhotoSource, of: label, to: sourceURL)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    
    private func link(_ title: String, of photo: String, to url: URL) -> some View {
        button(title, of: photo) { openURL(url) }
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
    }
    
    /// Has its own button style, without which one tap on the row would open all of its links.
    private func button(_ title: String, of photo: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.vertical, 8)
        }
        .buttonStyle(ChatPhotoCreditLinkStyle())
        .accessibilityLabel("\(photo), \(title)")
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
    let onPhotoCredits: () -> Void
    
    @State private var noticeCredit: ChatArtwork.Credit?
    
    var body: some View {
        Button(credit.labelWithLicence) {
            if credit.notice != nil {
                noticeCredit = credit
            } else {
                onPhotoCredits()
            }
        }
        .buttonStyle(.compound(.textLink, size: .small))
        .chatPhotoLicenceNoticeSheet(credit: $noticeCredit)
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

struct ChatPhotoCreditLine_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        lines
            .previewDisplayName("Light")
        
        lines
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Dark")
    }
    
    /// The restricted photo's file never shows in previews, but its credit is plain text.
    private static var lines: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach([ChatArtwork.photoPeytoLake, .photoManedWolfSmiling].compactMap(\.credit)) { credit in
                ChatPhotoCreditLine(credit: credit) { }
            }
        }
        .padding(16)
        .background(.compound.bgCanvasDefault)
    }
}
