//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ChatPhotoLicenceNoticeScreen: View {
    let credit: ChatArtwork.Credit
    let notice: ChatArtwork.LicenceNotice
    
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(credit.label)
                        .font(.compound.bodyLGSemibold)
                        .foregroundStyle(.compound.textPrimary)
                    Text(notice.copyright)
                    Text(credit.licence.name)
                }
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textSecondary)
                .accessibilityElement(children: .combine)
                
                Text(notice.terms)
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        .navigationTitle(UntranslatedL10n.guaChatThemePhotoLicenceNoticeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.actionClose) {
                    dismiss()
                }
            }
        }
    }
}

extension View {
    /// Can open over the photo credits sheet.
    func chatPhotoLicenceNoticeSheet(credit: Binding<ChatArtwork.Credit?>) -> some View {
        sheet(item: credit) { credit in
            if let notice = credit.notice {
                ElementNavigationStack {
                    ChatPhotoLicenceNoticeScreen(credit: credit, notice: notice)
                }
            }
        }
    }
}

struct ChatPhotoLicenceNoticeScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        screen
            .previewDisplayName("Light")
        
        screen
            .background(.compound.bgCanvasDefault)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Dark")
    }
    
    /// Only the restricted photo has a notice. Its file never shows in previews, but its credit is plain text.
    @ViewBuilder
    private static var screen: some View {
        if let credit = ChatArtwork.photoManedWolfSmiling.credit, let notice = credit.notice {
            ElementNavigationStack {
                ChatPhotoLicenceNoticeScreen(credit: credit, notice: notice)
            }
        }
    }
}
