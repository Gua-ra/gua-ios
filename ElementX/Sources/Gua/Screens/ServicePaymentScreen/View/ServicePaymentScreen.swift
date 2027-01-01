//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ServicePaymentScreen: View {
    @Bindable var context: ServicePaymentScreenViewModel.Context
    
    @Environment(\.serviceCardStrings) private var strings
    @State private var navigationBarHeight: CGFloat = .zero
    @State private var contentHeight: CGFloat = .zero
    @State private var footerHeight: CGFloat = .zero
    @State private var amountBottom = CGFloat.infinity
    @State private var isContentBelow = false
    
    private var viewState: ServicePaymentScreenViewState {
        context.viewState
    }
    
    private var title: String {
        guard let sheet = viewState.sheet else { return viewState.cardTitle ?? "" }
        return switch viewState.step {
        case .loading, .unavailable, .choose, .amount, .pay, .qrCode: sheet.texts[.title]
        case .returned, .expired: sheet.texts[.returnBar]
        case .settled: viewState.payment?.title ?? sheet.texts[.title]
        }
    }
    
    var body: some View {
        ElementNavigationStack {
            ScrollView {
                ServicePaymentStep(context: context, amountBottom: $amountBottom)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, viewState.hasFooter ? 0 : 12)
                    .frame(maxWidth: .infinity)
                    .readHeight($contentHeight)
            }
            // Resets the scroll position when the step changes.
            .id(viewState.step)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .top) { pinnedAmount }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY - geometry.contentInsets.bottom < geometry.contentSize.height - 1
            } action: { _, isBelow in
                isContentBelow = isBelow
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ServicePaymentFooter(context: context)
                    .overlay(alignment: .top) {
                        if isContentBelow, viewState.hasFooter {
                            ServiceCardColors.outline
                                .frame(height: 1)
                        }
                    }
                    .readHeight($footerHeight)
            }
            .background(.compound.bgCanvasDefault)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { navigationBarHeight = $0 }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .sheet(item: $context.appToChoose) { app in
            if let sheet = viewState.sheet {
                ServicePaymentTargetSheet(app: app, texts: sheet.texts) {
                    context.send(viewAction: .chooseTarget($0, app))
                }
                .serviceLocale(viewState.locale)
            }
        }
        .presentationDetents([.height(navigationBarHeight + contentHeight + footerHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.compound.bgCanvasDefault)
        .onChange(of: viewState.step) {
            amountBottom = .infinity
            AccessibilityNotification.ScreenChanged().post()
        }
        .onChange(of: viewState.announcement) { _, announcement in
            if let announcement, let language = viewState.locale?.language {
                // Announcements do not inherit the language of the view.
                UIAccessibility.post(notification: .announcement,
                                     argument: NSAttributedString(string: announcement, attributes: [.accessibilitySpeechLanguage: language]))
            } else if let announcement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }
    
    @ViewBuilder
    private var pinnedAmount: some View {
        // The scroll view extends behind the navigation bar.
        if viewState.step == .pay, amountBottom < navigationBarHeight, let sheet = viewState.sheet, let details = viewState.details {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        pinnedTexts(sheet: sheet, details: details)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        pinnedTexts(sheet: sheet, details: details)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                ServiceCardColors.outline
                    .frame(height: 1)
                    .padding(.horizontal, 20)
            }
            .background(.compound.bgCanvasDefault)
            // VoiceOver reads the same values from the amount box.
            .accessibilityHidden(true)
        }
    }
    
    @ViewBuilder
    private func pinnedTexts(sheet: ServicePaymentSheet, details: ServicePaymentScreenViewState.Details) -> some View {
        Text(sheet.formatted(minor: details.minor))
            .font(.compound.bodyLG.bold())
            .monospacedDigit()
        Text(details.payee.name)
            .font(.compound.bodyMD)
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if viewState.canGoBack {
            ToolbarItem(placement: .topBarLeading) {
                backButton
            }
        }
        ToolbarItem(placement: .primaryAction) {
            ToolbarButton(role: .cancel(title: viewState.sheet?.texts[.close] ?? strings[.close])) {
                context.send(viewAction: .close)
            }
        }
    }
    
    private var backButton: some View {
        let title = viewState.sheet?.texts[.back] ?? strings[.back]
        return Button { context.send(viewAction: .back) } label: {
            if #available(iOS 26, *) {
                // Explicit colour, as in ToolbarButton. With the default tint, iOS 27 renders the icon white on white in light mode.
                CompoundIcon(\.chevronLeft)
                    .foregroundStyle(.compound.iconPrimary)
                    .accessibilityLabel(title)
            } else {
                HStack(spacing: 4) {
                    CompoundIcon(\.chevronLeft)
                        .foregroundStyle(.compound.iconPrimary)
                    Text(title)
                }
            }
        }
    }
}

private struct ServicePaymentStep: View {
    let context: ServicePaymentScreenViewModel.Context
    var isSmallScreen = UIScreen.main.bounds.height < 700
    @Binding var amountBottom: CGFloat
    
    @Environment(\.serviceCardStrings) private var strings
    
    private var viewState: ServicePaymentScreenViewState {
        context.viewState
    }
    
    var body: some View {
        if let sheet = viewState.sheet {
            switch viewState.step {
            case .loading:
                ServicePaymentLoadingStep(reference: viewState.cardTitle, title: sheet.texts[.choose], message: sheet.texts[.chooseLoading])
            case .unavailable:
                unavailable(title: sheet.texts[.unavailableTitle], message: sheet.texts[.unavailableText], retry: sheet.texts[.retry])
            case .choose:
                ServicePaymentChooseStep(context: context, sheet: sheet)
            case .amount:
                ServicePaymentAmountStep(context: context, sheet: sheet)
            case .pay:
                ServicePaymentPayStep(context: context, sheet: sheet, isSmallScreen: isSmallScreen, amountBottom: $amountBottom)
            case .qrCode:
                ServicePaymentQRCodeStep(context: context, sheet: sheet)
            case .returned, .expired:
                ServicePaymentReturnStep(context: context, sheet: sheet)
            case .settled:
                settled(texts: sheet.texts)
            }
        } else if viewState.step == .unavailable {
            unavailable(title: strings[.paymentUnavailableTitle],
                        message: strings[.paymentUnavailableMessage],
                        retry: strings[.tryAgain])
        } else {
            ServicePaymentLoadingStep(reference: nil, title: nil, message: strings[.loading])
        }
    }
    
    private func unavailable(title: String, message: String, retry: String) -> some View {
        VStack(spacing: 0) {
            ServicePaymentMessage(icon: \.offline, title: title, message: message)
            Button(retry) { context.send(viewAction: .retry) }
                .buttonStyle(.compound(.primary))
        }
    }
    
    private func settled(texts: ServicePaymentTexts) -> some View {
        VStack(spacing: 0) {
            ServicePaymentMessage(icon: \.info,
                                  title: viewState.payment?.message ?? viewState.payment?.title ?? "",
                                  message: viewState.payment?.detail)
            Button { context.send(viewAction: .openPortal) } label: {
                Label(texts[.openPortal], icon: \.popOut, iconSize: .custom(22), relativeTo: .title)
            }
            .serviceOutlinedButton()
            .accessibilityAddTraits(.isLink)
        }
    }
}

private extension ServicePaymentScreenViewState {
    var announcement: String? {
        guard step == .pay, let sheet else { return nil }
        return if let failedLaunch {
            failedLaunch.app.openFailedText
        } else if isCopyFirstShown {
            sheet.texts[.copyFirst]
        } else {
            switch copyState {
            case .copied: sheet.texts[.copied]
            case .failed: sheet.texts[.copyFailed]
            case .notCopied: amountNoticeText
            }
        }
    }
}

private struct ServicePaymentFooter: View {
    let context: ServicePaymentScreenViewModel.Context
    
    var body: some View {
        VStack(spacing: 0) {
            if context.viewState.hasFooter, let sheet = context.viewState.sheet {
                ServicePaymentReceiptButton(context: context, title: sheet.texts[.sendReceipt], kind: .secondary)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .background(.compound.bgCanvasDefault)
    }
}

private extension ServicePaymentScreenViewState {
    var hasFooter: Bool {
        step == .qrCode && canSendReceipt
    }
}

private struct ServicePaymentTargetSheet: View {
    @Environment(\.dismiss) private var dismiss
    
    let app: ServicePaymentApp
    let texts: ServicePaymentTexts
    let choose: (ServicePaymentTarget) -> Void
    
    @State private var contentHeight: CGFloat = .zero
    private let topPadding = 19.0
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(app.choice?.title ?? app.name)
                        .font(.compound.headingSMSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if let message = app.choice?.message {
                        Text(message)
                            .font(.compound.bodyLG)
                            .foregroundStyle(ServiceCardColors.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
                
                ForEach(app.targets) { target in
                    ServicePaymentRowButton(label: target.name, detail: target.detail) { choose(target) }
                }
                
                Button(texts[.cancel]) { dismiss() }
                    .buttonStyle(.compound(.tertiary))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .readHeight($contentHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, topPadding) // For the drag indicator
        .presentationDetents([.height(contentHeight + topPadding)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.compound.bgCanvasDefault)
    }
}

struct ServicePaymentScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        screen(.previewChoose())
            .previewDisplayName("Choose")
        screen(.previewPay())
            .previewDisplayName("Pay")
        screen(.previewPay())
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("Pay dark")
        screen(.previewPay())
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Pay large text")
        ServicePaymentTargetSheet(app: ServicePaymentSheet.mock.apps[2], texts: ServicePaymentSheet.mock.texts) { _ in }
            .background(.compound.bgCanvasDefault)
            .previewDisplayName("Two apps")
        screen(.preview(.loading, sheet: nil))
            .previewDisplayName("Loading without texts")
        screen(.preview(.unavailable, sheet: nil))
            .previewDisplayName("Unavailable without texts")
        screen(.preview(.unavailable, sheet: nil), locale: ServiceLocale("pt-BR"))
            .previewDisplayName("Unavailable in Portuguese")
    }
    
    private static func screen(_ state: ServicePaymentScreenViewState, locale: ServiceLocale? = nil) -> some View {
        var state = state
        state.locale = locale
        return ServicePaymentScreen(context: ServicePaymentScreenViewModelType(initialViewState: state).context)
            .serviceLocale(locale)
    }
}

struct ServicePaymentSteps_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        variants(of: "Choose", [.previewChoose(isWarning: true), .previewChoose(), .preview(.loading)])
        variants(of: "Amount", [.previewAmount("1.000,00"), .previewAmount("4.000,00")])
        variants(of: "Pay", [.previewPay(code: nil), .previewPay()])
        steps([.previewPay()], isSmallScreen: true)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Pay small screen")
        variants(of: "Copied", [.previewPay(copyState: .copied) { $0.lastUsedAppID = "app1" }])
        variants(of: "Changed", [.previewPay(code: .mock(minor: 100_000, open: 168_000)) { $0.amountNotice = .changed(earlierMinor: 168_000) },
                                 .previewPay { $0.isCopyFirstShown = true }])
        variants(of: "Another amount", [.previewPay { $0.amountNotice = .selectedOther; $0.lastUsedAppID = "app2" }])
        variants(of: "Copy failed", [.previewPay(copyState: .failed) { $0.isCodeShown = true; $0.isCodeRevealed = true }])
        variants(of: "App failed", [.previewPay(copyState: .copied) { state in
            state.chosenTargetIDs = ["app3": "app3b"]
            state.failedLaunch = state.sheet.map { .init(app: $0.apps[0], target: $0.apps[0].targets[0]) }
        }])
        variants(of: "QR code", [.previewPay(step: .qrCode)])
        variants(of: "Part of the balance", [.previewPay(code: nil, typed: "1.000,00"), .previewPay(code: .mock(minor: 100_000, open: 168_000), typed: "1.000,00")])
        variants(of: "Part of the balance QR code", [.previewPay(step: .qrCode, code: .mock(minor: 100_000, open: 168_000), typed: "1.000,00")])
        variants(of: "Return", [.previewPay(step: .returned, code: .mock(minor: 100_000, open: 168_000), typed: "1.000,00"),
                                .previewPay(step: .returned, code: .mock(minor: 432_000, note: "The receipt will be checked by hand."))])
        variants(of: "Expired", [.previewPay(step: .expired, code: .mock(minor: 100_000, open: 168_000), typed: "1.000,00")])
        variants(of: "Nothing to pay", [.preview(.unavailable), .previewSettled])
    }
    
    @ViewBuilder
    private static func variants(of name: String, _ states: [ServicePaymentScreenViewState]) -> some View {
        steps(states)
            .previewLayout(.sizeThatFits)
            .previewDisplayName(name)
        steps(states)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("\(name) dark")
        steps(states)
            .dynamicTypeSize(.accessibility3)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("\(name) large text")
    }
    
    private static func steps(_ states: [ServicePaymentScreenViewState], isSmallScreen: Bool = false) -> some View {
        VStack(spacing: 40) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                let context = ServicePaymentScreenViewModelType(initialViewState: state).context
                VStack(spacing: 0) {
                    ServicePaymentStep(context: context, isSmallScreen: isSmallScreen, amountBottom: .constant(.infinity))
                    ServicePaymentFooter(context: context)
                        .padding(.horizontal, -20)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(.compound.bgCanvasDefault)
    }
}

private extension ServicePaymentScreenViewState {
    static func preview(_ step: Step, sheet: ServicePaymentSheet? = .mock) -> Self {
        var state = Self(cardTitle: "Pottery class", canSendReceipt: true)
        state.step = step
        state.sheet = sheet
        state.payment = .mock()
        state.readAt = .mock
        return state
    }
    
    static func previewChoose(isWarning: Bool = false) -> Self {
        var state = preview(.choose)
        if isWarning {
            state.payment = .mock(notice: .init(icon: .check, text: "Your tickets are held until tomorrow."),
                                  warning: .init(text: "You created a code for these tickets today at 14:05. If you paid, send the receipt before you create another one.",
                                                 action: "I paid, send receipt"),
                                  options: [.mockChildTickets, .mockAllTickets],
                                  payFirst: .init(ref: "drawing", text: "Drawing class fills up first. Pay for it before this one.", action: "Open Drawing class"))
        }
        return state
    }
    
    static func previewAmount(_ amount: String) -> Self {
        var state = preview(.amount)
        state.selectedOption = .mockTyped
        state.bindings.amount = amount
        return state
    }
    
    static func previewPay(step: Step = .pay,
                           code: ServicePaymentCode? = .mock(),
                           copyState: CopyState = .notCopied,
                           typed: String? = nil,
                           _ change: (inout Self) -> Void = { _ in }) -> Self {
        var state = preview(step)
        state.selectedOption = typed == nil ? .mockChildTickets : .mockTyped
        state.bindings.amount = typed ?? ""
        state.details = code.map(Details.init)
        state.code = step == .expired ? nil : code?.code
        state.copyState = copyState
        change(&state)
        return state
    }
    
    static var previewSettled: Self {
        var state = preview(.settled)
        state.payment = .mock(state: .paid, message: "Nothing to pay", detail: "All tickets are paid. The receipts still have to be checked.")
        return state
    }
}
