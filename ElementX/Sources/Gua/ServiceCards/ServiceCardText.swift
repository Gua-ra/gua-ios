//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum ServiceCardText {
    /// Lengths in Unicode scalar values.
    enum MaxLength {
        static let title = 60
        static let label = 40
        static let amount = 24
        static let other = 120
    }
    
    private static let paymentKeyMarker = "br.gov.bcb.pix"
    private static let maxDigits = 10
    private static let uuidLength = 36
    private static let uuidHyphens: Set = [8, 13, 18, 23]
    /// Invisible letters and marks that are not in the Unicode category for format characters.
    private static let blankScalars: Set<Unicode.Scalar> = ["\u{034F}", "\u{115F}", "\u{1160}", "\u{3164}", "\u{FFA0}"]
    
    static func isAllowed(_ text: String) -> Bool {
        let folded = text.lowercased()
        return !text.unicodeScalars.contains(where: isHidden)
            && !hasLongNumber(text)
            && !hasUUID(text)
            && !["://", "@", paymentKeyMarker].contains { folded.containsExactly($0) }
    }
    
    /// Counts digits across spaces, punctuation, symbols and marks. Only a letter resets the count.
    private static func hasLongNumber(_ text: String) -> Bool {
        var digits = 0
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .decimalNumber, .letterNumber, .otherNumber:
                digits += 1
            default:
                digits = scalar.properties.isAlphabetic ? 0 : digits
            }
            if digits > maxDigits {
                return true
            }
        }
        return false
    }
    
    private static func hasUUID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        return bytes.indices.dropLast(uuidLength - 1).contains { start in
            (0..<uuidLength).allSatisfy { offset in
                let byte = bytes[start + offset]
                return uuidHyphens.contains(offset) ? byte == UInt8(ascii: "-") : isHexDigit(byte)
            }
        }
    }
    
    private static func isHexDigit(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"), UInt8(ascii: "A")...UInt8(ascii: "F"): true
        default: false
        }
    }
    
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: blankScalars.contains(scalar)
        }
    }
}

nonisolated extension String {
    /// Compares bytes. `contains` matches canonically equivalent text and only at grapheme boundaries.
    func containsExactly(_ other: String) -> Bool {
        utf8.firstRange(of: other.utf8) != nil
    }
}

nonisolated extension String {
    var keepingAmountsTogether: String {
        keepingTogether(at: Array(self).offsetsOfSpacesInAmounts)
    }
    
    var keepingShortWordsWithTheNext: String {
        keepingTogether(at: Array(self).offsetsOfSpacesAfterShortWords)
    }
    
    private func keepingTogether(at offsets: [Int]) -> String {
        var characters = Array(self)
        for offset in offsets {
            characters[offset] = "\u{00A0}"
        }
        return String(characters)
    }
}

nonisolated extension AttributedString {
    var keepingAmountsTogether: AttributedString {
        keepingTogether(at: Array(characters).offsetsOfSpacesInAmounts)
    }
    
    var keepingShortWordsWithTheNext: AttributedString {
        keepingTogether(at: Array(characters).offsetsOfSpacesAfterShortWords)
    }
    
    private func keepingTogether(at offsets: [Int]) -> AttributedString {
        var text = self
        for offset in offsets {
            let start = text.characters.index(text.startIndex, offsetBy: offset)
            text.characters.replaceSubrange(start..<text.characters.index(after: start), with: ["\u{00A0}"])
        }
        return text
    }
}

nonisolated struct ServiceCardStrings: Sendable {
    enum Key: String, CaseIterable, Sendable {
        case valuesFrom = "gua_service_card_values_from"
        case updatedToday = "gua_service_card_updated_today"
        case updatedYesterday = "gua_service_card_updated_yesterday"
        case updatedOn = "gua_service_card_updated_on"
        case failed = "gua_service_card_failed"
        case seeCurrentValues = "gua_service_card_see_current_values"
        case tryAgain = "gua_service_card_try_again"
        case unavailable = "gua_service_card_unavailable"
        case connectTitleValues = "gua_service_connect_title_values"
        case connectTitlePay = "gua_service_connect_title_pay"
        case connectTitleNamed = "gua_service_connect_title_named"
        case connectMessage = "gua_service_connect_message"
        case connectMessagePay = "gua_service_connect_message_pay"
        case signIn = "gua_service_connect_sign_in"
        case openPortal = "gua_service_connect_open_portal"
        case connectError = "gua_service_connect_error"
        case paymentUnavailableTitle = "gua_service_payment_unavailable_title"
        case paymentUnavailableMessage = "gua_service_payment_unavailable_message"
        case loading = "common_loading"
        case notNow = "action_not_now"
        case close = "action_close"
        case back = "action_back"
        case attachmentFiles = "screen_room_attachment_source_files"
        case attachmentGallery = "screen_room_attachment_source_gallery"
        case attachmentCamera = "screen_room_attachment_source_camera"
        case cameraUnavailable = "error_camera_unavailable"
        case pickerFailed = "screen_media_picker_error_failed_selection"
        case uploadItemCount = "screen_media_upload_preview_item_count"
        case captionPlaceholder = "rich_text_editor_composer_caption_placeholder"
        case captionWarning = "screen_media_upload_preview_caption_warning"
        case send = "action_send"
        case info = "a11y_info"
        case ok = "action_ok"
        case cancel = "action_cancel"
        case photoPreview = "a11y_photo_preview"
        case videoPreview = "a11y_video_preview"
        case preparing = "common_preparing"
        case uploadFailedSending = "screen_media_upload_preview_error_failed_sending"
        case uploadFailedProcessing = "screen_media_upload_preview_error_failed_processing"
        case somethingWentWrong = "common_something_went_wrong"
        case uploadFailed = "screen_media_upload_preview_error_could_not_be_uploaded"
        case retry = "action_try_again"
        case uploadTooLargeTitle = "screen_media_upload_preview_error_too_large_title"
        case uploadTooLargeMessage = "screen_media_upload_preview_error_too_large_message"
        
        var takesTwoNumbers: Bool {
            self == .uploadItemCount
        }
        
        var table: String {
            rawValue.hasPrefix("gua_") ? "Untranslated" : "Localizable"
        }
    }
    
    let locale: ServiceLocale?
    
    subscript(_ key: Key) -> String {
        switch (key.table, locale) {
        case ("Untranslated", let locale?): UntranslatedL10n.tr(key.table, key.rawValue, languages: [locale.language])
        case ("Untranslated", nil): UntranslatedL10n.tr(key.table, key.rawValue)
        case (_, let locale?): L10n.tr(key.table, key.rawValue, languages: [locale.language])
        case (_, nil): L10n.tr(key.table, key.rawValue)
        }
    }
    
    func callAsFunction(_ key: Key, _ argument: String) -> String {
        switch (key.table, locale) {
        case ("Untranslated", let locale?): UntranslatedL10n.tr(key.table, key.rawValue, languages: [locale.language], argument)
        case ("Untranslated", nil): UntranslatedL10n.tr(key.table, key.rawValue, argument)
        case (_, let locale?): L10n.tr(key.table, key.rawValue, languages: [locale.language], argument)
        case (_, nil): L10n.tr(key.table, key.rawValue, argument)
        }
    }
    
    func callAsFunction(_ key: Key, _ first: Int, _ second: Int) -> String {
        switch (key.table, locale) {
        case ("Untranslated", let locale?): UntranslatedL10n.tr(key.table, key.rawValue, languages: [locale.language], first, second)
        case ("Untranslated", nil): UntranslatedL10n.tr(key.table, key.rawValue, first, second)
        case (_, let locale?): L10n.tr(key.table, key.rawValue, languages: [locale.language], first, second)
        case (_, nil): L10n.tr(key.table, key.rawValue, first, second)
        }
    }
}

nonisolated extension Date {
    func formattedServiceCardDay(now: Date = .now, locale: Locale = .autoupdatingCurrent) -> String {
        let isThisYear = Calendar.current.isDate(self, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
        let text = formatted(isThisYear ? style : style.year())
        guard Calendar.current.component(.day, from: self) == 1 else { return text }
        // Portuguese and French use an ordinal for the first day of a month, which `FormatStyle` omits.
        return switch locale.language.languageCode?.identifier {
        case "pt": text.replacing("1", with: "1º", maxReplacements: 1)
        case "fr": text.replacing("1", with: "1er", maxReplacements: 1)
        default: text
        }
    }
    
    func formattedServiceCardTime(locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }
}

private nonisolated extension [Character] {
    var offsetsOfSpacesInAmounts: [Int] {
        indices.dropFirst().dropLast().filter { offset in
            self[offset] == " " && (self[offset - 1].isCurrencySymbol && self[offset + 1].isNumber
                || self[offset - 1].isNumber && self[offset + 1].isCurrencySymbol)
        }
    }
    
    var offsetsOfSpacesAfterShortWords: [Int] {
        indices.dropFirst().dropLast().filter { offset in
            let word = self[..<offset].reversed().prefix { !$0.isWhitespace }
            return self[offset] == " " && 1...2 ~= word.count && word.allSatisfy(\.isLetter)
        }
    }
}
