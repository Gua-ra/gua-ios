//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The title of the card and the question or heading of a step.
struct ServicePaymentHeading: View {
    let reference: String?
    var title: String?
    /// For a reference that says what the code pays.
    var isReferenceBold = false
    var spacing = 1.0
    
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let reference {
                Text(reference)
                    .font(isReferenceBold ? .compound.bodyMDSemibold : .compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .serviceTextLine()
            }
            if let title {
                Text(title)
                    .font(.compound.headingMDBold)
                    .tracking(ServiceTextTracking.headingMD)
                    .foregroundStyle(.compound.textPrimary)
                    .serviceTextLine()
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The amount and who receives it, exactly as the code says.
struct ServicePaymentAmountBox: View {
    let sheet: ServicePaymentSheet
    let label: String
    /// Nil while the code is requested.
    let details: ServicePaymentScreenViewState.Details?
    let balanceRows: ServicePaymentScreenViewState.BalanceRows?
    /// Where the amount to pay ends, in the scroll view.
    var amountBottom = Binding.constant(CGFloat.infinity)
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let balanceRows {
                balanceRow(sheet.texts[.balanceLabel], minor: balanceRows.balance?.open, widestMinor: balanceRows.widestMinor)
                // A row has room of its own around its text, and the label below the line has none.
                ServiceCardDivider()
                    .padding(.top, 5)
                    .padding(.bottom, 9)
            }
            
            VStack(alignment: .leading, spacing: 0) {
                ServiceAmountLabel(text: label)
                if let details {
                    ServiceAmountText(sheet.attributed(minor: details.minor))
                } else {
                    ServicePaymentPlaceholder(width: 170, height: 24, color: ServiceCardColors.divider)
                        .padding(.top, 9)
                        .padding(.bottom, 8)
                }
            }
            .accessibilityElement(children: .combine)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).maxY } action: { amountBottom.wrappedValue = $0 }
            
            divider
            
            if let balanceRows {
                balanceRow(sheet.texts[.afterLabel], minor: balanceRows.balance?.after, widestMinor: balanceRows.widestMinor)
                ServiceBalancedText(sheet.texts[.afterNote])
                    .font(.compound.bodySM)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .serviceTextLine()
                divider
            }
            
            row(sheet.texts[.payeeLabel]) {
                VStack(alignment: .trailing, spacing: 0) {
                    // Keeps the height the names will have.
                    Text(details?.payee.name ?? " ")
                        .font(.compound.bodyMDSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .serviceTextLine()
                        .overlay(alignment: .trailing) {
                            if details == nil {
                                ServicePaymentPlaceholder(width: 120, height: 15, color: ServiceCardColors.divider)
                            }
                        }
                    Text(details?.payee.bank ?? " ")
                        .foregroundStyle(ServiceCardColors.secondaryText)
                        .serviceTextLine()
                }
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, balanceRows == nil ? 13 : 9)
        .padding(.bottom, 8)
        .serviceCardBox()
        // The copy button says that the code is on its way.
        .accessibilityHidden(details == nil)
    }
    
    private var divider: some View {
        ServiceCardDivider()
            .padding(.top, 9)
            .padding(.bottom, 3)
    }
    
    private func balanceRow(_ label: String, minor: Int64?, widestMinor: Int64?) -> some View {
        row(label) {
            if let widestMinor {
                // Over the largest amount it can be, so the row keeps its size, and the way it wraps, when the answer comes.
                rowAmount(widestMinor)
                    .hidden()
                    .overlay(alignment: .trailing) {
                        if let minor {
                            rowAmount(minor)
                        } else {
                            ServicePaymentPlaceholder(height: 15, color: ServiceCardColors.divider)
                        }
                    }
            } else if let minor {
                rowAmount(minor)
            }
        }
    }
    
    private func rowAmount(_ minor: Int64) -> some View {
        Text(sheet.formatted(minor: minor))
            .font(.compound.bodyMDSemibold)
            .monospacedDigit()
            .foregroundStyle(.compound.textPrimary)
            // As with the amount to pay, never in two lines or without its end.
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .fixedSize(horizontal: false, vertical: true)
            .serviceTextLine()
    }
    
    private func row(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        ServiceCardRowLayout {
            Text(label)
                .foregroundStyle(ServiceCardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        } value: {
            value()
        }
        .font(.compound.bodyMD)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Stands where a text will be, once the service has answered.
struct ServicePaymentPlaceholder: View {
    /// Nil takes the whole width it is given.
    var width: Double?
    let height: Double
    var color: Color = .compound.bgSubtlePrimary
    
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color)
            .frame(width: width.map { CGFloat($0) }, height: height)
    }
}

/// The primary button of the app, with a title that stays readable while the button is off.
struct ServicePrimaryButtonStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        if isEnabled {
            Button(configuration).buttonStyle(.compound(.primary))
        } else {
            Button(configuration).buttonStyle(Disabled())
        }
    }
    
    private struct Disabled: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(.compound.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(.compound.bgSubtleSecondary, in: .capsule)
        }
    }
}

/// A row that leads on, with an amount when it already has one.
struct ServicePaymentRowButton: View {
    let label: String
    let detail: String?
    var amount: String?
    var note: String?
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    ServiceCardRowLayout(alignment: .center, wrappedAlignment: .leading) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(label)
                                .font(.compound.bodyLGSemibold)
                                .foregroundStyle(.compound.textPrimary)
                                .serviceTextLine()
                            if let detail {
                                Text(detail)
                                    .font(.compound.bodyMD)
                                    .foregroundStyle(ServiceCardColors.secondaryText)
                                    .serviceTextLine()
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } value: {
                        if let amount {
                            Text(amount)
                                .font(.compound.bodyLG.bold())
                                .monospacedDigit()
                                .foregroundStyle(.compound.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let note {
                        Text(note)
                            .font(.compound.bodySM)
                            .foregroundStyle(ServiceCardColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                
                CompoundIcon(\.chevronRight, size: .custom(22), relativeTo: .compound.bodyLG)
                    .foregroundStyle(.compound.iconSecondary)
                    // The room is for the text.
                    .dynamicTypeSize(.large)
            }
            .padding(.leading, 15)
            .padding(.trailing, 9)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .contentShape(.rect)
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ServiceCardColors.outline)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Offers the room's own attachment sources, so a receipt is sent like any other file.
struct ServicePaymentReceiptButton: View {
    let context: ServicePaymentScreenViewModel.Context
    let title: String
    let kind: CompoundButtonStyle.Kind
    var size: CompoundButtonStyle.Size = .large
    
    @Environment(\.serviceCardStrings) private var strings
    
    var body: some View {
        if context.viewState.canSendReceipt {
            if kind == .secondary {
                menu.serviceOutlinedButton(size: size)
            } else {
                menu.buttonStyle(.compound(kind, size: size))
            }
        }
    }
    
    private var menu: some View {
        Menu {
            Button { context.send(viewAction: .sendReceipt(.file)) } label: {
                Label(strings[.attachmentFiles], icon: \.attachment)
            }
            Button { context.send(viewAction: .sendReceipt(.photoLibrary)) } label: {
                Label(strings[.attachmentGallery], icon: \.image)
            }
            Button { context.send(viewAction: .sendReceipt(.camera)) } label: {
                Label(strings[.attachmentCamera], icon: \.takePhoto)
            }
        } label: {
            Label(title, icon: \.attachment, iconSize: .custom(22), relativeTo: .title)
                .frame(maxWidth: size == .large ? nil : .infinity, minHeight: size == .large ? nil : 30)
                // The full width of a notice is still narrow for a long title.
                .padding(.horizontal, size == .large ? 0 : -8)
        }
        .menuStyle(.button)
    }
}

/// The code as text, for a person who has to copy it by hand.
struct ServicePaymentCodeText: View {
    let code: ServiceSecret
    let hint: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(code.value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.compound.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.compound.bgSubtleSecondary, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(ServiceCardColors.outline)
                }
            Text(hint)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        }
    }
}

struct ServicePaymentCodeToggle: View {
    /// A row of the sheet, or a link below a message.
    var isRow = false
    let isCodeShown: Bool
    let texts: ServicePaymentTexts
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(texts[isCodeShown ? .hideCode : .showCode])
                    .font(isRow ? .compound.bodyLGSemibold : .compound.bodyMDSemibold)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: isRow ? .infinity : nil, alignment: .leading)
                CompoundIcon(isCodeShown ? \.chevronUp : \.chevronDown, size: isRow ? .custom(22) : .small, relativeTo: .compound.bodyMD)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.compound.textLinkExternal)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The line above a row that belongs to nothing before it.
struct ServicePaymentRowRule: View {
    var body: some View {
        Color.compound.borderInteractiveSecondary
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// Why there is nothing to do in the sheet now.
struct ServicePaymentMessage: View {
    let icon: KeyPath<CompoundIcons, Image>
    let title: String
    let message: String?
    
    var body: some View {
        VStack(spacing: 0) {
            CompoundIcon(icon, size: .custom(30), relativeTo: .compound.headingMD)
                .foregroundStyle(.compound.iconSecondary)
                .padding(13)
                .background(.compound.bgSubtleSecondary, in: .rect(cornerRadius: 16))
                .accessibilityHidden(true)
                .padding(.bottom, 14)
            
            ServiceBalancedText(title)
                .font(.compound.headingMDBold)
                .tracking(ServiceTextTracking.headingMD)
                .foregroundStyle(.compound.textPrimary)
                .serviceTextLine()
                .accessibilityAddTraits(.isHeader)
            
            if let message {
                ServiceBalancedText(message)
                    .font(.compound.bodyLG)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .serviceTextLine()
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 6)
        .padding(.top, 14)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
    }
}

/// A text whose lines are about equally long, so that no single word is left for the last one.
struct ServiceBalancedText: View {
    let text: String
    
    init(_ text: String) {
        self.text = text.keepingShortWordsWithTheNext
    }
    
    var body: some View {
        BalancedLines {
            Text(text)
        }
    }
}

private struct BalancedLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let size = text.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        guard let width = proposal.width, width.isFinite else { return size }
        
        var tooNarrow = size.width / 2
        var wideEnough = size.width
        while wideEnough - tooNarrow > 1 {
            let middle = (tooNarrow + wideEnough) / 2
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > size.height {
                tooNarrow = middle
            } else {
                wideEnough = middle
            }
        }
        return CGSize(width: wideEnough.rounded(.up), height: size.height)
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
