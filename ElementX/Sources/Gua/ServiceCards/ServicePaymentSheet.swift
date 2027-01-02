//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CoreGraphics
import Foundation
import ImageIO

/// Localized strings and payment apps provided by the service, which can add payment methods and banks without an app update.
/// Fetch the sheet each time it opens and do not persist it.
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
    
    /// The approved service locale takes precedence over the locale of the sheet. A mismatch must not block the payment.
    func formatting(in serviceLocale: ServiceLocale?) -> ServicePaymentSheet {
        guard let serviceLocale else { return self }
        if ServiceLocale(locale.identifier) != serviceLocale {
            MXLog.info("The locale of the payment sheet differs from the approved service locale. Using the approved locale.")
        }
        var sheet = self
        sheet.locale = serviceLocale.locale
        return sheet
    }
    
    func formattedTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }
    
    /// Parses a user-entered amount. Points and commas are interchangeable because the locales of the keyboard and the sheet can differ.
    /// The last separator is the decimal separator when at most `fractionDigits` digits follow it. All others are grouping separators.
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
    
    /// The currency symbol has the `numberSymbol` attribute. Its position depends on the locale.
    func attributed(minor: Int64) -> AttributedString {
        (Decimal(minor) / pow(10, fractionDigits)).formatted(.currency(code: currency).locale(locale).attributed)
    }
}

nonisolated struct ServicePaymentTexts: Hashable, Sendable {
    /// JSON keys of the required localized strings. A sheet with a missing key is rejected.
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
        case time
        case max
        case amount
    }
    
    static let maxLength = 240
    
    private let texts: [Key: String]
    let selectedOther: String?
    
    subscript(key: Key) -> String {
        texts[key] ?? ""
    }
    
    func text(_ key: Key, _ placeholder: Placeholder, _ value: String) -> String {
        self[key].replacingOccurrences(of: "{\(placeholder.rawValue)}", with: value)
    }
}

nonisolated struct ServicePaymentApp: Hashable, Identifiable, Sendable {
    struct Choice: Hashable, Sendable {
        let title: String
        let message: String
        let switchLabel: String
    }
    
    let id: String
    let name: String
    /// Nil when the logo is missing or invalid.
    let logo: ServicePaymentLogo?
    let darkLogo: ServicePaymentLogo?
    /// `0xRRGGBB`.
    let background: UInt32?
    let openFailedText: String
    let choice: Choice?
    /// One target, or two when `choice` is set.
    let targets: [ServicePaymentTarget]
}

nonisolated struct ServicePaymentTarget: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let detail: String?
    /// Universal links in order of preference. Empty when only the App Store page can be opened.
    let links: [URL]
    let storeURL: URL?
}

nonisolated struct ServicePaymentLogo: Hashable, Sendable {
    private static let maxBytes = 40 * 1024
    private static let maxPixels = 1024
    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    
    private let data: Data
    
    init?(base64: String) {
        guard base64.utf8.count <= Self.maxBytes * 4 / 3 + 4,
              let data = Data(base64Encoded: base64),
              data.count <= Self.maxBytes, data.starts(with: Self.signature) else {
            return nil
        }
        self.data = data
    }
    
    /// Checks the dimensions in the header before decoding. A small file can decompress to a very large bitmap.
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
    /// Not an initializer: an additional `init` with a `String` would make `map(AttributedString.init)` ambiguous.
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
    
    /// - Parameter text: Must use non-breaking spaces within amounts.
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

// The content rules of `ServiceCardText` do not apply to this response, which has separate limits. Any violation other than
// invalid logo data rejects the entire sheet, and the payment button opens the portal instead.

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
        // Rejects blank text, which `optionalSheetText` treats as missing.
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
    
    private static func link(_ string: String) throws -> URL {
        guard GuaMessageActionParser.isAllowedURL(string), !string.contains(where: { "?#".contains($0) }), let url = URL(string: string) else {
            throw ServiceCardFormatError(field: "ios_links")
        }
        return url
    }
    
    /// Accept only a numeric App Store ID from the service, not a URL.
    private static func storeURL(_ identifier: String) throws -> URL {
        guard (1...15).contains(identifier.utf8.count), identifier.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
              let url = URL(string: "https://apps.apple.com/app/id\(identifier)") else {
            throw ServiceCardFormatError(field: "app_store")
        }
        return url
    }
}

/// RGB colour as `0xRRGGBB`.
nonisolated extension UInt32 {
    /// White and black text have the same contrast at a relative luminance of 0.179.
    var isDarkBackground: Bool {
        relativeLuminance < 0.179
    }
    
    /// WCAG contrast ratio, from 1 to 21.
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
