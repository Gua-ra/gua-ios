//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ServicePaymentLoadingStep: View {
    let reference: String?
    let title: String?
    let message: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if reference != nil || title != nil {
                ServicePaymentHeading(reference: reference, title: title)
                    .padding(.bottom, 2)
            }
            ForEach([84.0, 112, 100, 176], id: \.self) { labelWidth in
                HStack(spacing: 8) {
                    ServicePaymentPlaceholder(width: labelWidth, height: 17)
                    Spacer()
                    // The last row represents the custom amount option, which has no fixed amount.
                    if labelWidth < 176 {
                        ServicePaymentPlaceholder(width: 86, height: 17)
                    }
                }
                .padding(.leading, 15)
                .padding(.trailing, 9)
                .frame(minHeight: 60)
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(ServiceCardColors.outline)
                }
            }
            .accessibilityHidden(true)
            
            HStack(spacing: 9) {
                ProgressView()
                    .accessibilityHidden(true)
                Text(message)
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
            }
            .padding(.horizontal, 2)
            .padding(.top, 4)
        }
    }
}

struct ServicePaymentChooseStep: View {
    let context: ServicePaymentScreenViewModel.Context
    let sheet: ServicePaymentSheet
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ServicePaymentHeading(reference: context.viewState.payment?.title, title: sheet.texts[.choose])
                .padding(.bottom, 2)
            
            if let changeMessage = context.viewState.changeMessage {
                ServiceNoticeBox(style: .neutral, text: AttributedString.boldingAmounts(in: changeMessage))
                    .padding(.bottom, 4)
            }
            if let payment = context.viewState.payment {
                notices(of: payment)
                ForEach(payment.options) { option in
                    ServicePaymentRowButton(label: option.label,
                                            detail: option.detail,
                                            amount: amount(of: option),
                                            note: option.note) {
                        context.send(viewAction: .select(option))
                    }
                }
                if let payFirst = payment.payFirst {
                    payFirstNotice(payFirst)
                        .padding(.bottom, 4)
                }
            }
            if let readAt = context.viewState.readAt {
                Text(sheet.texts.text(.updated, .time, sheet.formattedTime(readAt)))
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
            }
        }
    }
    
    @ViewBuilder
    private func notices(of payment: ServicePayment) -> some View {
        ForEach([payment.message, payment.detail].compactMap(\.self), id: \.self) { text in
            Text(text)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        }
        if let notice = payment.notice {
            ServiceNoticeBox(style: .neutral, icon: notice.icon, text: AttributedString(notice.text))
                .padding(.bottom, 4)
        }
        if let warning = payment.warning {
            ServiceNoticeBox(style: .warning, text: AttributedString.boldingFirstSentence(of: warning.text), accessoryPlacement: .fullWidth) {
                ServicePaymentReceiptButton(context: context, title: warning.action, kind: .secondary, size: .medium)
                    .background(.compound.bgCanvasDefault, in: .capsule)
            }
            .padding(.bottom, 4)
        }
    }
    
    private func payFirstNotice(_ payFirst: ServicePayment.CardToPayFirst) -> some View {
        ServiceNoticeBox(style: .neutral, text: AttributedString(payFirst.text)) {
            ServiceLinkButton(title: payFirst.action, icon: \.chevronRight) { context.send(viewAction: .payFirstCard) }
        }
    }
    
    private func amount(of option: ServicePayment.Option) -> String? {
        switch option.amount {
        case .fixed(let minor): sheet.formatted(minor: minor)
        case .typed: nil
        }
    }
}

struct ServicePaymentAmountStep: View {
    @Bindable var context: ServicePaymentScreenViewModel.Context
    let sheet: ServicePaymentSheet
    
    @FocusState private var isFocused: Bool
    
    private var isTooHigh: Bool {
        context.viewState.isTypedAmountTooHigh
    }
    
    private var maximum: String {
        sheet.formatted(minor: context.viewState.typedRange?.upperBound ?? 0)
    }
    
    private var currencySymbol: String {
        let amount = sheet.attributed(minor: 0)
        return amount.runs.first { $0.numberSymbol == .currency }.map { String(amount[$0.range].characters) } ?? ""
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ServicePaymentHeading(reference: [context.viewState.payment?.title, context.viewState.selectedOption?.label].compactMap(\.self).joined(separator: " · "),
                                  title: sheet.texts[.amountTitle])
            
            VStack(alignment: .leading, spacing: 8) {
                field
                if isTooHigh {
                    ServiceErrorLine(text: sheet.texts.text(.amountTooHigh, .max, maximum))
                } else {
                    Text(sheet.texts.text(.amountHint, .max, maximum))
                        .font(.compound.bodyMD)
                        .foregroundStyle(ServiceCardColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .serviceTextLine()
                        .padding(.horizontal, 2)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 14)
            
            Button(sheet.texts[.continue]) { context.send(viewAction: .confirmAmount) }
                .buttonStyle(ServicePrimaryButtonStyle())
                .disabled(context.viewState.selectedMinor == nil)
        }
        .onAppear { isFocused = true }
    }
    
    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(currencySymbol)
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(ServiceCardColors.secondaryText)
                // Matches the baseline offset of the currency symbol in `ServiceAmountText`.
                .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 5 }
                .accessibilityHidden(true)
            TextField("", text: $context.amount)
                .font(.compound.headingLGBold)
                .monospacedDigit()
                .foregroundStyle(.compound.textPrimary)
                .keyboardType(.decimalPad)
                .autocorrectionDisabled()
                .focused($isFocused)
                .accessibilityLabel(sheet.texts[.amountTitleShort])
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.compound.bgSubtleSecondary, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isTooHigh ? ServiceCardColors.error : isFocused ? .compound.textLinkExternal : ServiceCardColors.outline,
                              lineWidth: 2)
        }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }
}

struct ServicePaymentReturnStep: View {
    let context: ServicePaymentScreenViewModel.Context
    let sheet: ServicePaymentSheet
    
    private var isExpired: Bool {
        context.viewState.step == .expired
    }
    
    private var text: ServicePaymentTexts.Key {
        if isExpired {
            .expired
        } else {
            // The service includes a note when the receipt requires manual review.
            context.viewState.details?.note == nil ? .returnText : .returnTextManual
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ServicePaymentHeading(reference: context.viewState.details?.reference, title: sheet.texts[.returnTitle], isReferenceBold: true, spacing: 8)
            ServicePaymentAmountBox(sheet: sheet, label: sheet.texts[.returnAmountLabel], details: context.viewState.details, balanceRows: context.viewState.balanceRows)
                .padding(.top, 10)
            Text(sheet.texts[text].keepingShortWordsWithTheNext)
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
                .padding(.top, 12)
                .padding(.bottom, 14)
            
            VStack(spacing: 8) {
                ServicePaymentReceiptButton(context: context, title: sheet.texts[.sendReceipt], kind: .primary)
                Button(sheet.texts[isExpired ? .newCode : .notPaid]) {
                    context.send(viewAction: isExpired ? .requestNewCode : .notPaid)
                }
                .serviceOutlinedButton()
            }
        }
    }
}

struct ServicePaymentQRCodeStep: View {
    let context: ServicePaymentScreenViewModel.Context
    let sheet: ServicePaymentSheet
    
    /// Create the image in `body`, not in `onChange`. On iOS 27, ImageRenderer crashes when an image is added after the first layout.
    @State private var qrCodes = QRCodeImages()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ServicePaymentHeading(reference: context.viewState.details?.reference, title: sheet.texts[.otherDevice], isReferenceBold: true)
            ServicePaymentAmountBox(sheet: sheet, label: sheet.texts[.payLabel], details: context.viewState.details, balanceRows: context.viewState.balanceRows)
                .padding(.top, 10)
            
            image(qrCodes.image(for: context.viewState.code))
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            
            VStack(spacing: 6) {
                ServiceBalancedText(sheet.texts[.scan])
                    .font(.compound.bodyMD)
                    .serviceTextLine()
                ServiceBalancedText(sheet.texts[.check])
                    .font(.compound.bodyMDSemibold)
                    .serviceTextLine()
            }
            .foregroundStyle(.compound.textPrimary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            
            if let code = context.viewState.code {
                ServicePaymentRowRule()
                    .padding(.top, 10)
                ServicePaymentCodeToggle(isRow: true, isCodeShown: context.viewState.isCodeShown, texts: sheet.texts) {
                    context.send(viewAction: .toggleCode)
                }
                if context.viewState.isCodeShown {
                    ServicePaymentCodeText(code: code, hint: sheet.texts[.holdToCopy])
                }
            }
        }
    }
    
    /// Black on white in both colour schemes. Some scanners cannot read inverted codes.
    private func image(_ qrCode: UIImage?) -> some View {
        ZStack {
            if let qrCode {
                Image(uiImage: qrCode)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(sheet.texts[.scan])
            }
        }
        .frame(width: 186, height: 186)
        // With the one-module margin of the image, provides the four-module quiet zone that QR code readers require for codes longer than
        // 86 bytes. The quiet zone of shorter codes is narrower.
        .padding(11)
        .background(.white, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.black.opacity(0.15))
        }
    }
}

private final class QRCodeImages {
    private var code: ServiceSecret?
    private var image: UIImage?
    
    func image(for code: ServiceSecret?) -> UIImage? {
        if code != self.code {
            self.code = code
            image = code.flatMap { UIImage(qrCodeData: Data($0.value.utf8)) }
        }
        return image
    }
}
