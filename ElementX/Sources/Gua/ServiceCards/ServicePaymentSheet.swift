//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CoreGraphics
import Foundation
import ImageIO

/// Every text and every app of the payment sheet. The service sends them, so another payment
/// method or bank needs no new version of the app. Read once per opening of the sheet and never saved.
nonisolated struct ServicePaymentSheet: Hashable, Sendable {
    static let maxApps = 8
    static let maxTargets = 2
    static let maxLinks = 3
    
    let texts: ServicePaymentTexts
    let apps: [ServicePaymentApp]
    private var locale: Locale
    private let currency: String
    private let fractionDigits: Int
    
    func formatted(minor: Int64) -> String {
        String(attributed(minor: minor).characters)
    }
    
    /// The language of the card's approval wins over the sheet's own for amounts, dates and times, so that they match
    /// the app's texts around them. A different one is only noted: a label must never keep anyone from paying.
    func formatting(in serviceLocale: ServiceLocale?) -> ServicePaymentSheet {
        guard let serviceLocale else { return self }
        if ServiceLocale(locale.identifier) != serviceLocale {
            MXLog.info("The payment sheet names another language than its card's approval, whose language is used.")
        }
        var sheet = self
        sheet.locale = serviceLocale.locale
        return sheet
    }
    
    /// The time of `date` in the language of the sheet, on this device's clock.
    func formattedTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }
    
    /// Reads a typed amount. The keyboard follows the device and the sheet its own locale, so a point and a comma mean the
    /// same: the last one starts the decimals when few enough digits follow it, and every other one groups by thousands.
    func minor(from text: String) -> Int64? {
        let parts = text.split(omittingEmptySubsequences: false) { ".,".contains($0) }
        guard parts.joined().utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }), let first = parts.first, let last = parts.last else {
            return nil
        }
        
        let hasDecimals = parts.count > 1 && last.count <= fractionDigits
        let decimals = hasDecimals ? last : ""
        let groups = hasDecimals ? parts.dropLast() : parts[...]
        guard groups.count == 1 || ((1...3).contains(first.count) && groups.dropFirst().allSatisfy { $0.count == 3 }) else {
            return nil
        }
        return Int64(groups.joined() + decimals + String(repeating: "0", count: fractionDigits - decimals.count))
    }
    
    /// The currency sign carries a `numberSymbol`, wherever the locale puts it.
    func attributed(minor: Int64) -> AttributedString {
        (Decimal(minor) / pow(10, fractionDigits)).formatted(.currency(code: currency).locale(locale).attributed)
    }
}

nonisolated struct ServicePaymentTexts: Hashable, Sendable {
    /// The names of the texts every service sends. A sheet that misses one is not shown.
    enum Key: String, CaseIterable, Sendable {
        case title, choose
        case chooseLoading = "choose_loading"
        case updated
        case amountTitle = "amount_title"
        case amountTitleShort = "amount_title_short"
        case amountHint = "amount_hint"
        case amountTooHigh = "amount_too_high"
        case `continue`
        case payLabel = "pay_label"
        case payeeLabel = "payee_label"
        case balanceLabel = "balance_label"
        case afterLabel = "after_label"
        case afterNote = "after_note"
        case stepCopy = "step_copy"
        case copy, copying, copied
        case copyAgain = "copy_again"
        case copyFailed = "copy_failed"
        case showCode = "show_code"
        case hideCode = "hide_code"
        case holdToCopy = "hold_to_copy"
        case changed
        case copyFirst = "copy_first"
        case stepOpen = "step_open"
        case paste
        case pasteAfterManualCopy = "paste_after_manual_copy"
        case check, after
        case lastOpened = "last_opened"
        case storeIOS = "store_ios"
        case storeAndroid = "store_android"
        case storeHintIOS = "store_hint_ios"
        case otherDevice = "other_device"
        case otherDeviceDetail = "other_device_detail"
        case scan
        case returnTitle = "return_title"
        case returnBar = "return_bar"
        case returnAmountLabel = "return_amount_label"
        case returnText = "return_text"
        case returnTextManual = "return_text_manual"
        case sendReceipt = "send_receipt"
        case notPaid = "not_paid"
        case expired
        case newCode = "new_code"
        case unavailableTitle = "unavailable_title"
        case unavailableText = "unavailable_text"
        case retry
        case openPortal = "open_portal"
        case back, close, cancel
    }
    
    enum Placeholder: String, Sendable {
        /// In `updated`.
        case time
        /// In `amountHint` and `amountTooHigh`.
        case max
        /// In `changed`.
        case amount
    }
    
    static let maxLength = 240
    
    private let texts: [Key: String]
    /// Nil from a service that does not send it.
    let selectedOther: String?
    
    subscript(key: Key) -> String {
        texts[key] ?? ""
    }
    
    func text(_ key: Key, _ placeholder: Placeholder, _ value: String) -> String {
        self[key].replacingOccurrences(of: "{\(placeholder.rawValue)}", with: value)
    }
}

/// An app that can receive the copied code.
nonisolated struct ServicePaymentApp: Hashable, Identifiable, Sendable {
    /// Asked first when the name stands for two apps.
    struct Choice: Hashable, Sendable {
        let title: String
        let message: String
        /// Changes an earlier choice.
        let switchLabel: String
    }
    
    let id: String
    /// Also the accessibility label of the logo.
    let name: String
    /// Nil when there is no usable logo. The name takes its place.
    let logo: ServicePaymentLogo?
    let darkLogo: ServicePaymentLogo?
    /// `0xRRGGBB`.
    let background: UInt32?
    let openFailedText: String
    let choice: Choice?
    /// One, or two with a choice.
    let targets: [ServicePaymentTarget]
}

nonisolated struct ServicePaymentTarget: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let detail: String?
    /// Universal links, in the order to try them. Empty when only the store page can be opened.
    let links: [URL]
    let storeURL: URL?
}

nonisolated struct ServicePaymentLogo: Hashable, Sendable {
    private static let maxBytes = 40 * 1024
    private static let maxPixels = 1024
    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    
    private let data: Data
    
    /// Nil for anything but a small PNG. Its dimensions are read when it is decoded.
    init?(base64: String) {
        guard base64.utf8.count <= Self.maxBytes * 4 / 3 + 4,
              let data = Data(base64Encoded: base64),
              data.count <= Self.maxBytes, data.starts(with: Self.signature) else {
            return nil
        }
        self.data = data
    }
    
    /// The size comes from the header first, so a small file cannot unpack into a huge bitmap.
    @concurrent func image() async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...Self.maxPixels).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...Self.maxPixels).contains(height) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

nonisolated extension AttributedString {
    /// Bold up to the end of the first sentence, when more follows it.
    /// Not an initializer: another one from a `String` would make `map(AttributedString.init)` ambiguous.
    static func boldingFirstSentence(of text: String) -> AttributedString {
        var result = AttributedString(text)
        var firstEnd: String.Index?
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            firstEnd = range.upperBound
            stop = true
        }
        guard let firstEnd, firstEnd < text.endIndex, let range = Range(text.startIndex..<firstEnd, in: result) else { return result }
        result[range].inlinePresentationIntent = .stronglyEmphasized
        return result
    }
    
    /// - Parameter text: Without a breaking space inside an amount.
    static func boldingAmounts(in text: String) -> AttributedString {
        var result = AttributedString(text)
        for word in text.split(separator: " ") where word.contains(where: \.isCurrencySymbol) && word.contains(where: \.isNumber) {
            guard let start = word.firstIndex(where: { !$0.isPunctuation }), let end = word.lastIndex(where: { !$0.isPunctuation }),
                  let range = Range(start...end, in: result) else { continue }
            result[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }
}

// MARK: - Reading

// The content rules of the cards do not cover this answer. It has limits of its own, and one broken one refuses it all:
// the pay button then opens the portal.

nonisolated extension ServicePaymentSheet {
    init(_ object: ServiceCardObject) throws {
        guard try object.integer("v") == 1 else {
            throw ServiceCardFormatError(field: "v")
        }
        
        let locale = try object.required(object.string("locale"), "locale")
        guard Self.isLanguageTag(locale) else {
            throw ServiceCardFormatError(field: "locale")
        }
        let currency = try object.required(object.string("currency"), "currency")
        guard currency.utf8.count == 3, currency.utf8.allSatisfy({ (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) }) else {
            throw ServiceCardFormatError(field: "currency")
        }
        
        self.locale = Locale(identifier: locale)
        self.currency = currency
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        fractionDigits = formatter.maximumFractionDigits
        
        texts = try ServicePaymentTexts(object.required(object.object("texts"), "texts"))
        apps = try object.objects("apps").map(ServicePaymentApp.init)
        guard apps.count <= Self.maxApps, Set(apps.map(\.id)).count == apps.count else {
            throw ServiceCardFormatError(field: "apps")
        }
    }
    
    private static func isLanguageTag(_ tag: String) -> Bool {
        let parts = tag.split(separator: "-", omittingEmptySubsequences: false)
        return (1...4).contains(parts.count) && parts.allSatisfy { part in
            (2...8).contains(part.utf8.count) && part.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil) }
        }
    }
}

private nonisolated extension ServicePaymentTexts {
    init(_ object: ServiceCardObject) throws {
        texts = try Dictionary(uniqueKeysWithValues: Key.allCases.map { try ($0, object.sheetText($0.rawValue)) })
        // Unlike `optionalSheetText`, this refuses a blank one.
        selectedOther = try object.string("selected_other") == nil ? nil : object.sheetText("selected_other")
    }
}

private nonisolated extension ServicePaymentApp {
    init(_ object: ServiceCardObject) throws {
        id = try object.identifier("id")
        name = try object.sheetText("name")
        logo = try object.string("logo").flatMap(ServicePaymentLogo.init)
        darkLogo = try object.string("logo_dark").flatMap(ServicePaymentLogo.init)
        background = try object.color("background")
        openFailedText = try object.sheetText("failed_ios")
        targets = try object.objects("targets").map(ServicePaymentTarget.init)
        guard (1...ServicePaymentSheet.maxTargets).contains(targets.count), Set(targets.map(\.id)).count == targets.count else {
            throw ServiceCardFormatError(field: "targets")
        }
        choice = targets.count > 1 ? try Choice(object.required(object.object("choose"), "choose")) : nil
    }
}

private nonisolated extension ServicePaymentApp.Choice {
    init(_ object: ServiceCardObject) throws {
        title = try object.sheetText("title")
        message = try object.sheetText("message_ios")
        switchLabel = try object.sheetText("switch")
    }
}

private nonisolated extension ServicePaymentTarget {
    init(_ object: ServiceCardObject) throws {
        id = try object.identifier("id")
        name = try object.sheetText("name")
        detail = try object.optionalSheetText("detail")
        links = try object.strings("ios_links").map(Self.link)
        storeURL = try object.string("app_store").map(Self.storeURL)
        guard links.count <= ServicePaymentSheet.maxLinks else {
            throw ServiceCardFormatError(field: "ios_links")
        }
        guard !links.isEmpty || storeURL != nil else {
            throw ServiceCardFormatError(field: "app_store")
        }
    }
    
    /// The URL grammar of the buttons already leaves no room for user info.
    private static func link(_ string: String) throws -> URL {
        guard GuaMessageActionParser.isAllowedURL(string), !string.contains(where: { "?#".contains($0) }), let url = URL(string: string) else {
            throw ServiceCardFormatError(field: "ios_links")
        }
        return url
    }
    
    /// Only the number comes from the service, never an address.
    private static func storeURL(_ identifier: String) throws -> URL {
        guard (1...15).contains(identifier.utf8.count), identifier.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
              let url = URL(string: "https://apps.apple.com/app/id\(identifier)") else {
            throw ServiceCardFormatError(field: "app_store")
        }
        return url
    }
}

/// The colour of an app, as `0xRRGGBB`.
nonisolated extension UInt32 {
    /// At the luminance where white and black text contrast equally.
    var isDarkBackground: Bool {
        relativeLuminance < 0.179
    }
    
    /// The contrast ratio of two colours, from 1 to 21.
    func contrast(with other: UInt32) -> Double {
        let luminances = [relativeLuminance, other.relativeLuminance].sorted()
        return (luminances[1] + 0.05) / (luminances[0] + 0.05)
    }
    
    private var relativeLuminance: Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((self >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}

private nonisolated extension ServiceCardObject {
    func sheetText(_ key: String) throws -> String {
        try required(optionalSheetText(key), key)
    }
    
    /// Blank text reads as missing.
    func optionalSheetText(_ key: String) throws -> String? {
        guard let text = try string(key), !text.trimmingGuaWhiteSpace().isEmpty else { return nil }
        guard text.unicodeScalars.count <= ServicePaymentTexts.maxLength else {
            throw ServiceCardFormatError(field: key)
        }
        return text
    }
    
    func identifier(_ key: String) throws -> String {
        let identifier = try required(string(key), key)
        guard ServiceCardParser.isRef(identifier) else {
            throw ServiceCardFormatError(field: key)
        }
        return identifier
    }
    
    func color(_ key: String) throws -> UInt32? {
        guard let text = try string(key) else { return nil }
        guard text.utf8.count == 7, text.hasPrefix("#"), text.unicodeScalars.dropFirst().allSatisfy(\.properties.isASCIIHexDigit),
              let color = UInt32(text.dropFirst(), radix: 16) else {
            throw ServiceCardFormatError(field: key)
        }
        return color
    }
}
