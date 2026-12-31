//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ServicePaymentPayStep: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    // Scaled like a title, which grows less than body text.
    @ScaledMetric(relativeTo: .title) private var numberCircleSize = 26.0
    @ScaledMetric(relativeTo: .title) private var numberSize = 15.0
    @ScaledMetric(relativeTo: .body) private var titleMiddle = 6.0
    
    let context: ServicePaymentScreenViewModel.Context
    let sheet: ServicePaymentSheet
    /// Places the hints above the apps, where they are visible without scrolling.
    let isSmallScreen: Bool
    @Binding var amountBottom: CGFloat
    
    private var viewState: ServicePaymentScreenViewState {
        context.viewState
    }
    
    private var texts: ServicePaymentTexts {
        sheet.texts
    }
    
    private var hintsComeFirst: Bool {
        isSmallScreen || dynamicTypeSize >= .xxLarge
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ServicePaymentHeading(reference: viewState.details?.reference ?? viewState.payment?.title, isReferenceBold: true)
            ServicePaymentAmountBox(sheet: sheet, label: texts[.payLabel], details: viewState.details, balanceRows: viewState.balanceRows, amountBottom: $amountBottom)
                .padding(.top, 8)
            if let note = viewState.details?.note {
                ServiceNoticeBox(style: .neutral, text: AttributedString(note))
                    .padding(.top, 10)
            }
            
            copySection
                .padding(.top, 10)
            openSection
                .padding(.top, 11)
            
            ServicePaymentRowRule()
                .padding(.top, 8)
            otherDeviceRow
        }
    }
    
    private var copySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            stepTitle(1, texts[.stepCopy], isCurrent: viewState.copyState != .copied)
            
            if let notice = viewState.amountNotice, let text = viewState.amountNoticeText {
                noticeBox(notice, text: text)
                    .padding(.bottom, 4)
            }
            if viewState.isCopyFirstShown {
                ServiceNoticeBox(style: .warning, text: AttributedString(texts[.copyFirst], attributes: .init().inlinePresentationIntent(.stronglyEmphasized)))
                    .padding(.bottom, 4)
            }
            
            if viewState.code == nil {
                Button { } label: {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(texts[.copying])
                    }
                }
                .buttonStyle(ServicePrimaryButtonStyle())
                .disabled(true)
            } else if viewState.copyState == .copied {
                copiedRow
            } else {
                Button { context.send(viewAction: .copyCode) } label: {
                    Label(texts[.copy], icon: \.copy, iconSize: .custom(22), relativeTo: .title)
                }
                .buttonStyle(.compound(.primary))
            }
            
            if viewState.copyState == .failed, let code = viewState.code {
                failedCopy(code: code)
            }
        }
    }
    
    @ViewBuilder
    private func noticeBox(_ notice: ServicePaymentScreenViewState.AmountNotice, text: String) -> some View {
        switch notice {
        case .selectedOther: ServiceNoticeBox(style: .neutral, text: AttributedString(text))
        case .changed: ServiceNoticeBox(style: .warning, text: AttributedString.boldingFirstSentence(of: text))
        }
    }
    
    private var copiedRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                copiedLabel
                Spacer(minLength: 10)
                copyAgainButton
            }
            
            VStack(alignment: .leading, spacing: 0) {
                copiedLabel
                    .padding(.top, 5)
                copyAgainButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 15)
        .padding(.trailing, 19)
        .padding(.vertical, 3)
        .background(ServiceCardColors.positiveBackground, in: .rect(cornerRadius: 25))
        .overlay {
            RoundedRectangle(cornerRadius: 25)
                .strokeBorder(ServiceCardColors.positiveIcon)
        }
    }
    
    private var copiedLabel: some View {
        HStack(spacing: 8) {
            CompoundIcon(\.checkCircleSolid, size: .custom(22), relativeTo: .title)
                .foregroundStyle(ServiceCardColors.positiveIcon)
                .accessibilityHidden(true)
            Text(texts[.copied])
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    private var copyAgainButton: some View {
        Button { context.send(viewAction: .copyCode) } label: {
            Text(texts[.copyAgain])
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(.compound.textLinkExternal)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
    
    private func failedCopy(code: ServiceSecret) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ServiceErrorLine(text: texts[.copyFailed])
                .padding(.top, 3)
            ServicePaymentCodeToggle(isCodeShown: viewState.isCodeShown, texts: texts) {
                context.send(viewAction: .toggleCode)
            }
            if viewState.isCodeShown {
                ServicePaymentCodeText(code: code, hint: texts[.holdToCopy])
            }
        }
    }
    
    private var openSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepTitle(2, texts[.stepOpen], isCurrent: viewState.hasCodeToPaste)
            ServiceBalancedText(texts[viewState.copyState == .failed && viewState.hasCodeToPaste ? .pasteAfterManualCopy : .paste])
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .serviceTextLine()
                .padding(.top, 4)
            
            if hintsComeFirst {
                hints
                    .padding(.top, 10)
            }
            
            apps
                .padding(.top, hintsComeFirst ? 12 : 10)
            if let failedLaunch = viewState.failedLaunch {
                failure(failedLaunch)
                    .padding(.top, 10)
            }
            ForEach(sheet.apps.filter { $0.choice != nil && viewState.chosenTarget(of: $0) != nil }) { app in
                ServiceLinkButton(title: app.choice?.switchLabel ?? app.name, icon: \.chevronRight) {
                    context.send(viewAction: .switchTarget(app))
                }
            }
            if sheet.apps.contains(where: { $0.targets.contains(where: \.links.isEmpty) }) {
                ServiceBalancedText(texts[.storeHintIOS])
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textPrimary)
                    .serviceTextLine()
                    .padding(.top, 6)
            }
            
            if !hintsComeFirst {
                hints
                    .padding(.top, 8)
            }
        }
    }
    
    private var hints: some View {
        VStack(alignment: .leading, spacing: 5) {
            ServiceBalancedText(texts[.check])
                .font(.compound.bodyLGSemibold)
                .serviceTextLine()
            ServiceBalancedText(texts[.after])
                .font(.compound.bodyMD)
                .serviceTextLine()
        }
        .foregroundStyle(.compound.textPrimary)
    }
    
    private var columnCount: Int {
        dynamicTypeSize.isAccessibilitySize ? 1 : 2
    }
    
    private var apps: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: sheet.apps.count, by: columnCount)), id: \.self) { start in
                GridRow {
                    ForEach(sheet.apps[start..<min(start + columnCount, sheet.apps.count)]) { app in
                        ServicePaymentAppButton(app: app,
                                                target: viewState.chosenTarget(of: app),
                                                texts: texts,
                                                isLastOpened: app.id == viewState.lastUsedAppID) {
                            context.send(viewAction: .openApp(app))
                        }
                    }
                }
            }
        }
    }
    
    private func failure(_ failedLaunch: ServicePaymentScreenViewState.FailedLaunch) -> some View {
        ServiceNoticeBox(style: .warning, text: AttributedString.boldingFirstSentence(of: failedLaunch.app.openFailedText)) {
            if failedLaunch.target.storeURL != nil {
                ServiceLinkButton(title: texts[.storeIOS], icon: \.popOut) { context.send(viewAction: .openStoreAfterFailure) }
                    .accessibilityAddTraits(.isLink)
            }
        }
    }
    
    private var otherDeviceRow: some View {
        Button { context.send(viewAction: .payWithOtherDevice) } label: {
            HStack(spacing: 10) {
                CompoundIcon(\.qrCode, size: .custom(22), relativeTo: .compound.bodyLG)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    ServiceBalancedText(texts[.otherDevice])
                        .font(.compound.bodyLGSemibold)
                        .serviceTextLine()
                    ServiceBalancedText(texts[.otherDeviceDetail])
                        .font(.compound.bodyMD)
                        .foregroundStyle(ServiceCardColors.secondaryText)
                        .serviceTextLine()
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                CompoundIcon(\.chevronRight, size: .custom(22), relativeTo: .compound.bodyLG)
                    .dynamicTypeSize(.large)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.compound.textLinkExternal)
            .padding(.vertical, 4)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(viewState.code == nil)
    }
    
    private func stepTitle(_ number: Int, _ title: String, isCurrent: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number.formatted(.number.locale(locale)))
                .font(.system(size: numberSize, weight: .bold))
                .foregroundStyle(isCurrent ? .compound.textOnSolidPrimary : ServiceCardColors.boxNumber)
                .frame(width: numberCircleSize, height: numberCircleSize)
                .background(isCurrent ? .compound.bgActionPrimaryRest : ServiceCardColors.box, in: .circle)
                // Aligns the circle with the capital letters of the first line.
                .alignmentGuide(.firstTextBaseline) { [titleMiddle] in $0[VerticalAlignment.center] + titleMiddle }
            ServiceBalancedText(title)
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(isCurrent ? .compound.textPrimary : ServiceCardColors.secondaryText)
                .serviceTextLine()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct ServicePaymentAppButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    
    let app: ServicePaymentApp
    /// Nil until the user chooses between two apps with the same name.
    let target: ServicePaymentTarget?
    let texts: ServicePaymentTexts
    let isLastOpened: Bool
    let action: () -> Void
    
    @State private var logoImage: CGImage?
    
    private var logo: ServicePaymentLogo? {
        colorScheme == .dark ? app.darkLogo ?? app.logo : app.logo
    }
    
    /// Whether the current logo is designed for a light background.
    private var hasLightLogo: Bool {
        logo != nil && logo == app.logo
    }
    
    private var background: Color {
        if let background = app.background {
            Color(chatBackgroundHex: background)
        } else if hasLightLogo {
            .white
        } else {
            .compound.bgCanvasDefault
        }
    }
    
    private var contentColorScheme: ColorScheme {
        if let background = app.background {
            background.isDarkBackground ? .dark : .light
        } else {
            hasLightLogo ? .light : colorScheme
        }
    }
    
    /// `0x101317` and `0xFFFFFF` must match the dark and light values of `bgCanvasDefault`, the background of the sheet.
    private var needsOutline: Bool {
        guard let color = app.background ?? (hasLightLogo ? 0xFFFFFF : nil) else { return true }
        return color.contrast(with: colorScheme == .dark ? 0x101317 : 0xFFFFFF) < 3
    }
    
    private var details: [String] {
        var details = [String]()
        if app.choice != nil, let target {
            details.append(target.name)
        }
        if (target ?? app.targets.first)?.links.isEmpty == true {
            details.append(texts[.storeIOS])
        }
        return details
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if isLastOpened {
                    lastOpenedTag
                        // Uses the colour scheme of the sheet. The other texts use `contentColorScheme`.
                        .environment(\.colorScheme, colorScheme)
                }
                name
                ForEach(details, id: \.self) { detail in
                    Text(detail)
                        .font(.compound.bodySM.weight(.medium))
                        .foregroundStyle(ServiceCardColors.appDetail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 5)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: details.isEmpty ? 72 : 80, maxHeight: .infinity)
            .environment(\.colorScheme, contentColorScheme)
            .background(background, in: .rect(cornerRadius: 12))
            .overlay {
                if needsOutline {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(ServiceCardColors.outline)
                }
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(app.name)
        .accessibilityValue((details + (isLastOpened ? [texts[.lastOpened]] : [])).joined(separator: ", "))
        .task(id: logo) {
            logoImage = await logo?.image()
        }
    }
    
    @ViewBuilder
    private var name: some View {
        if let logoImage {
            Image(decorative: logoImage, scale: displayScale)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxLogoSize.width, maxHeight: maxLogoSize.height)
        } else {
            Text(app.name)
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    /// Wide logos have a lower height limit to match the visual size of square logos. Accessibility text sizes use one column,
    /// which leaves space for larger logos.
    private var maxLogoSize: CGSize {
        let isWide = logoImage.map { $0.width > $0.height * 2 } ?? false
        let scale = dynamicTypeSize.isAccessibilitySize ? 1.4 : 1
        return CGSize(width: 134 * scale, height: (isWide ? 26 : 48) * scale)
    }
    
    private var lastOpenedTag: some View {
        Text(texts[.lastOpened])
            .font(.compound.bodySMSemibold)
            .foregroundStyle(.compound.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(.compound.bgCanvasDefault, in: .rect(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(ServiceCardColors.outline)
            }
    }
}
