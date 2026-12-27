//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Asks before the service's own sign-in opens, and names the address it opens at.
struct ServiceConnectSheet: View {
    let context: ServiceConnectSheetViewModel.Context
    
    @Environment(\.serviceCardStrings) private var strings
    @State private var contentHeight: CGFloat = .zero
    @State private var buttonsHeight: CGFloat = .zero
    @ScaledMetric(relativeTo: .subheadline) private var hostMiddle = 5.0
    private let topPadding = 19.0
    
    private var title: String {
        if let serviceName = context.viewState.serviceName {
            return strings(.connectTitleNamed, serviceName)
        }
        return switch context.viewState.purpose {
        case .seeValues: strings[.connectTitleValues]
        case .pay: strings[.connectTitlePay]
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.compound.headingMDBold)
                    .tracking(ServiceTextTracking.headingMD)
                    .foregroundStyle(.compound.textPrimary)
                    .serviceTextLine()
                    .accessibilityAddTraits(.isHeader)
                Text(strings[context.viewState.canPay ? .connectMessagePay : .connectMessage])
                    .font(.compound.bodyLG)
                    .foregroundStyle(.compound.textPrimary)
                    .serviceTextLine()
                host
                
                if context.viewState.hasFailed {
                    ServiceErrorLine(text: strings[.connectError])
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 18)
            .readHeight($contentHeight)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            buttons
                .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
                .readHeight($buttonsHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, topPadding) // For the drag indicator
        .presentationDetents([.height(contentHeight + buttonsHeight + topPadding)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.compound.bgCanvasDefault)
    }
    
    private var host: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            CompoundIcon(\.lockSolid, size: .xSmall, relativeTo: .compound.bodyMD)
                .accessibilityHidden(true)
                // Beside the first line of the address, at the middle of its capitals.
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + hostMiddle }
            // A break after a dot, so that no line ends with a hyphen that is not in the address.
            Text(context.viewState.host.replacingOccurrences(of: ".", with: ".\u{200B}"))
                .font(.compound.bodyMD)
                .serviceTextLine()
                .accessibilityLabel(context.viewState.host)
        }
        .foregroundStyle(ServiceCardColors.secondaryText)
    }
    
    private var buttons: some View {
        VStack(spacing: 8) {
            Button { context.send(viewAction: .signIn) } label: {
                if context.viewState.isConnecting {
                    ProgressView()
                        .accessibilityLabel(strings[.loading])
                } else {
                    Text(strings[.signIn])
                }
            }
            .buttonStyle(.compound(.primary))
            .disabled(context.viewState.isConnecting)
            
            Button { context.send(viewAction: .openPortal) } label: {
                Label(strings[.openPortal], icon: \.popOut, iconSize: .custom(22), relativeTo: .title)
            }
            .serviceOutlinedButton()
            .accessibilityAddTraits(.isLink)
            
            Button(strings[.notNow]) { context.send(viewAction: .cancel) }
                .buttonStyle(.compound(.tertiary))
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Previews

struct ServiceConnectSheet_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        sheet(.init(purpose: .pay, host: "craft.example.org"))
            .previewDisplayName("Pay")
        sheet(.init(purpose: .seeValues, host: "craft.example.org"))
            .previewDisplayName("See values")
        sheet(.init(purpose: .pay, host: "craft.example.org", hasFailed: true))
            .previewDisplayName("Failed")
        sheet(.init(purpose: .pay, host: "craft.example.org", hasFailed: true))
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Failed dark")
        sheet(.init(purpose: .pay, host: "craft.example.org"))
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Large text")
        sheet(.init(purpose: .pay, host: "craft.example.org", serviceName: "Craft", canPay: true))
            .previewDisplayName("Named")
        sheet(.init(purpose: .pay, host: "craft.example.org", serviceName: "Craft", canPay: true, locale: ServiceLocale("pt-BR"), hasFailed: true))
            .previewDisplayName("Named in Portuguese")
    }
    
    /// Outside a sheet the presentation background is not drawn.
    private static func sheet(_ state: ServiceConnectSheetViewState) -> some View {
        ServiceConnectSheet(context: ServiceConnectSheetViewModelType(initialViewState: state).context)
            .background(.compound.bgCanvasDefault)
            .serviceLocale(state.locale)
    }
}
