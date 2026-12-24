//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The colours of the box and of what stands in it. Around the box only the lines beside the title use one of them.
enum ServiceCardColors {
    static let box = dynamic(light: 0xE8F0F8, dark: 0x1B2833)
    static let boxBorder = dynamic(light: 0xA6ADB7, dark: 0x4F6273)
    static let divider = dynamic(light: 0xC9D3DE, dark: 0x3B4F61)
    static let secondaryText = dynamic(light: 0x4C5158, dark: 0xA3AAB4)
    static let track = dynamic(light: 0xFFFFFF, dark: 0x15222E)
    /// At least 3 to 1 against the box and against a sheet.
    static let outline = dynamic(light: 0x818A95, dark: 0x808994)
    static let attention = dynamic(light: 0xA81414, dark: 0xFF8A8A)
    static let attentionBackground = dynamic(light: 0xFDECEC, dark: 0x2C1A1A)
    static let progress = dynamic(light: 0x803F00, dark: 0xDB9F00)
    static let progressBackground = dynamic(light: 0xFFF2C1, dark: 0x2B2413)
    static let positive = dynamic(light: 0x005C45, dark: 0x1FC090)
    static let positiveBackground = dynamic(light: 0xF1FBF6, dark: 0x12302A)
    /// The number of a step that is not the current one, on the colour of the box.
    static let boxNumber = dynamic(light: 0x0B5490, dark: 0x7FC4FF)
    /// On the background of an app's button, which is light or dark in either theme.
    static let appDetail = dynamic(light: 0x33373D, dark: 0xFFFFFF)
    static let error = dynamic(light: 0xD51928, dark: 0xFF877C)
    static let positiveIcon = dynamic(light: 0x007A61, dark: 0x129A78)
    
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { UIColor(chatBackgroundHex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension ServiceCardIcon {
    var compoundIcon: KeyPath<CompoundIcons, Image> {
        switch self {
        case .bell: \.notifications
        case .receipt: \.document
        case .check: \.checkCircleSolid
        case .info: \.info
        }
    }
}

enum ServiceTextTracking {
    static let headingMD = -0.22
}

/// An amount with its currency sign small and raised.
struct ServiceAmountText: View {
    @Environment(\.redactionReasons) private var redactionReasons
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize = 15.3
    @ScaledMetric(relativeTo: .largeTitle) private var tracking = -0.68
    
    private let amount: AttributedString
    
    init(prefix: String?, text: String) {
        var amount = AttributedString(text)
        if let prefix {
            var symbol = AttributedString(prefix)
            symbol.numberSymbol = .currency
            amount = symbol + "\u{00A0}" + amount
        }
        self.init(amount)
    }
    
    /// - Parameter amount: The currency sign carries a `numberSymbol`.
    init(_ amount: AttributedString) {
        self.amount = amount
    }
    
    var body: some View {
        Text(styledAmount)
            .font(.compound.headingXLBold)
            .monospacedDigit()
            .foregroundStyle(.compound.textPrimary)
            // An amount in two lines, or without its end, would read as another one.
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(String(amount.characters))
    }
    
    private var styledAmount: AttributedString {
        var styled = amount
        styled.tracking = tracking
        for run in amount.runs where run.numberSymbol == .currency {
            styled[run.range].font = .system(size: symbolSize, weight: .semibold)
            styled[run.range].baselineOffset = symbolSize * 0.35
            styled[run.range].foregroundColor = ServiceCardColors.secondaryText
            styled[run.range].tracking = 0
        }
        return styled
    }
}

/// The small capitals above an amount.
struct ServiceAmountLabel: View {
    @ScaledMetric(relativeTo: .footnote) private var kerning = 0.65
    
    let text: String
    
    var body: some View {
        Text(text)
            .font(.compound.bodySMSemibold)
            .kerning(kerning)
            .textCase(.uppercase)
            .foregroundStyle(ServiceCardColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .serviceTextLine()
            // Capitals could be spelled out letter by letter.
            .accessibilityLabel(text)
    }
}

/// The label on the left and the text on the right, or below it when both do not fit in one line.
struct ServiceCardRowLayout<Label: View, Value: View>: View {
    var alignment = VerticalAlignment.firstTextBaseline
    /// Where the value stands when it needs a line of its own.
    var wrappedAlignment = Alignment.trailing
    @ViewBuilder let label: Label
    @ViewBuilder let value: Value
    
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: 0) {
                label
                Spacer(minLength: 10)
                value
            }
            
            VStack(alignment: .leading, spacing: 0) {
                label
                value
                    .frame(maxWidth: .infinity, alignment: wrappedAlignment)
            }
        }
    }
}

struct ServiceCardDivider: View {
    var body: some View {
        ServiceCardColors.divider
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// A coloured box for something to know or to do first.
struct ServiceNoticeBox<Accessory: View>: View {
    enum Style {
        case neutral, warning
    }
    
    enum AccessoryPlacement {
        case belowText, fullWidth
    }
    
    let style: Style
    var icon: ServiceCardIcon? = .info
    let text: AttributedString
    var accessoryPlacement = AccessoryPlacement.belowText
    @ViewBuilder let accessory: Accessory
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if let icon {
                    CompoundIcon(icon == .check ? \.checkCircle : icon.compoundIcon, size: .custom(22), relativeTo: .title)
                        .foregroundStyle(style == .warning ? ServiceCardColors.progress : .compound.iconSecondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.keepingShortWordsWithTheNext)
                        .font(.compound.bodyMD)
                        .foregroundStyle(.compound.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .serviceTextLine()
                    if accessoryPlacement == .belowText {
                        accessory
                            // The touch target of a link already ends below its text.
                            .padding(.bottom, -8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if accessoryPlacement == .fullWidth {
                accessory
            }
        }
        .padding(.horizontal, style == .warning ? 13 : 12)
        .padding(.vertical, style == .warning ? 13 : 11)
        .background(style == .warning ? ServiceCardColors.progressBackground : .compound.bgSubtleSecondary, in: .rect(cornerRadius: 10))
        .overlay {
            if style == .warning {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ServiceCardColors.progress)
            }
        }
    }
}

extension ServiceNoticeBox where Accessory == EmptyView {
    init(style: Style, icon: ServiceCardIcon? = .info, text: AttributedString) {
        self.init(style: style, icon: icon, text: text) { }
    }
}

struct ServiceErrorLine: View {
    let text: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            CompoundIcon(\.errorSolid, size: .small, relativeTo: .compound.bodyMD)
                .accessibilityHidden(true)
            Text(text)
                .font(.compound.bodyMDSemibold)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        }
        .foregroundStyle(ServiceCardColors.error)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A link in a line of its own, with a touch target of the usual height.
struct ServiceLinkButton: View {
    let title: String
    let icon: KeyPath<CompoundIcons, Image>
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Label(title, icon: icon, iconSize: .small, relativeTo: .compound.bodyMD)
                .labelStyle(.custom(spacing: 6, iconLayout: .trailing))
                .font(.compound.bodyMDSemibold)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.compound.textLinkExternal)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Leaves as much space around a text as there is between the lines inside one, which a text leaves out at its ends.
    func serviceTextLine() -> some View {
        padding(.vertical, 1)
    }
    
    /// The outline of a secondary button in a sheet, stronger than the one of the buttons in a message.
    func serviceOutlinedButton(size: CompoundButtonStyle.Size = .large) -> some View {
        buttonStyle(.compound(.secondary, size: size))
            .overlay {
                Capsule()
                    .strokeBorder(ServiceCardColors.outline)
                    .allowsHitTesting(false)
            }
    }
    
    /// The box that holds an amount and what belongs to it.
    func serviceCardBox() -> some View {
        background(ServiceCardColors.box, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ServiceCardColors.boxBorder)
            }
    }
}

extension EnvironmentValues {
    /// The app's own texts around a service's cards, in the language their approval names.
    @Entry var serviceCardStrings = ServiceCardStrings(locale: nil)
}

extension View {
    /// Shows the app's own texts, dates, times and numbers around a service's cards in the language their approval names,
    /// which VoiceOver then speaks them in. A sheet does not inherit it, so its content sets it again.
    func serviceLocale(_ locale: ServiceLocale?) -> some View {
        environment(\.serviceCardStrings, ServiceCardStrings(locale: locale))
            .transformEnvironment(\.locale) { value in
                if let locale {
                    value = locale.locale
                }
            }
    }
}
