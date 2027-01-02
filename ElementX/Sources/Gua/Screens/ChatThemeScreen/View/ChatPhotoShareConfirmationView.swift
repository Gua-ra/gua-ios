//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ChatPhotoShareConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    
    @State var isPrivacyExpanded = false
    let action: () -> Void
    
    @State private var scrollViewHeight: CGFloat = .zero
    @State private var buttonsHeight: CGFloat = .zero
    private let topPadding = 19.0
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                TitleAndIcon(title: UntranslatedL10n.guaChatThemePhotoShareTitle,
                             subtitle: UntranslatedL10n.guaChatThemePhotoShareMessage,
                             icon: \.image,
                             iconStyle: .defaultSolid)
                
                privacy
            }
            .padding(24)
            .readHeight($scrollViewHeight)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            buttons
                .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
                .readHeight($buttonsHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, topPadding) // For the drag indicator
        .presentationDetents([.height(scrollViewHeight + buttonsHeight + topPadding)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.compound.bgCanvasDefault)
    }
    
    private var privacy: some View {
        DisclosureGroup(isExpanded: $isPrivacyExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text(UntranslatedL10n.guaChatThemePhotoShareLink)
                Text(UntranslatedL10n.guaChatThemePhotoShareAdmins)
                Text(UntranslatedL10n.guaChatThemePhotoShareMembers)
                Text(UntranslatedL10n.guaChatThemePhotoShareRetention)
            }
            .font(.compound.bodyMD)
            .foregroundStyle(.compound.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(UntranslatedL10n.guaChatThemePhotoShareAbout)
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(.compound.textPrimary)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 12)
        }
        .tint(.compound.iconSecondary)
    }
    
    private var buttons: some View {
        VStack(spacing: 16) {
            Button(UntranslatedL10n.guaChatThemePhotoShareConfirm, action: action)
                .buttonStyle(.compound(.primary))
            
            Button(L10n.actionCancel, action: dismiss.callAsFunction)
                .buttonStyle(.compound(.tertiary))
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }
}

struct ChatPhotoShareConfirmationView_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        ChatPhotoShareConfirmationView { }
            .previewDisplayName("Collapsed")
        
        ChatPhotoShareConfirmationView(isPrivacyExpanded: true) { }
            .previewDisplayName("Expanded")
        
        // Outside a sheet the presentation background is not drawn.
        ChatPhotoShareConfirmationView(isPrivacyExpanded: true) { }
            .background(.compound.bgCanvasDefault)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Expanded dark")
        
        ChatPhotoShareConfirmationView(isPrivacyExpanded: true) { }
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Large text")
    }
}
