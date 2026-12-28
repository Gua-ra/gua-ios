//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing
import UIKit

struct ServicePaymentTests {
    // MARK: - Payment
    
    @Test
    func readsEveryField() throws {
        let payment = try payment(ServicePaymentFixtures.payment)
        
        #expect(payment.state == .open)
        #expect(payment.title == "Pay for Pottery class")
        #expect(payment.message == nil)
        #expect(payment.detail == "Starts 15 March")
        #expect(payment.notice == .init(icon: .info, text: "A receipt is being checked"))
        #expect(payment.warning == .init(text: "You may have paid already", action: "Send a receipt"))
        #expect(payment.options == [.init(id: "all", label: "All that is left", detail: "Adult tickets", note: nil, amount: .fixed(121_000)),
                                    .init(id: "other", label: "Another amount", detail: nil, note: nil, amount: .typed(100...121_000))])
        #expect(payment.payFirst == .init(ref: "drawing", text: "Drawing class fills up first", action: "Pay for Drawing class"))
    }
    
    @Test(arguments: ["paid", "review"])
    func onlyAnOpenPaymentHasOptions(state: String) throws {
        #expect(try payment(ServicePaymentFixtures.payment.setting("state", to: .string(state))).options.isEmpty)
        #expect(try payment(ServicePaymentFixtures.payment.setting("state", to: .string(state)).setting("options", to: nil)).options.isEmpty)
    }
    
    @Test
    func brokenPayments() {
        let valid = ServicePaymentFixtures.payment
        let option = ServicePaymentFixtures.option
        let typed = ServicePaymentFixtures.typedOption
        let broken: [JSONValue] = [
            valid.setting("state", to: .string("unknown")),
            valid.setting("state", to: nil),
            valid.setting("title", to: nil),
            valid.setting("options", to: nil),
            valid.setting("options", to: .array([])),
            valid.setting("options", to: .array([option, option])),
            valid.setting("options", to: .array([.string("all")])),
            valid.setting("options", to: .array([option.setting("minor", to: nil)])),
            valid.setting("options", to: .array([option.setting("minor", to: .int(0))])),
            valid.setting("options", to: .array([option.setting("minor", to: .int(-1))])),
            valid.setting("options", to: .array([option.setting("minor", to: .double(10.5))])),
            valid.setting("options", to: .array([option.setting("minor", to: .int(1 << 53))])),
            valid.setting("options", to: .array([option.setting("minor", to: .string("100"))])),
            valid.setting("options", to: .array([option.setting("min", to: .int(1))])),
            valid.setting("options", to: .array([typed.setting("max", to: nil)])),
            valid.setting("options", to: .array([typed.setting("max", to: .int(99))])),
            valid.setting("oldest_open", "ref", to: .string("../pottery")),
            valid.setting("notice", "text", to: .string("see https://craft.example.org")),
            valid.setting("warning", "action", to: nil)
        ]
        for value in broken {
            #expect(throws: ServiceCardFormatError.self, "\(value)") { try payment(value) }
        }
    }
    
    // MARK: - Code
    
    @Test
    func readsACode() throws {
        let code = try code(ServicePaymentFixtures.code)
        
        #expect(code.code.value == "PAY 0000 1111 2222 3333")
        #expect(code.minor == 121_000)
        #expect(code.payee == .init(name: "Craft Studio", bank: "Example Bank"))
        #expect(code.reference == "Pottery class")
        #expect(code.balance == .init(open: 200_000, after: 79000))
        #expect(code.showFor == 120)
        #expect(code.note == "Adult tickets")
        #expect(!"\(code)".contains("2222"), "Printing an answer never shows the code.")
        #expect(!String(reflecting: code).contains("2222"))
    }
    
    @Test
    func aCodeStaysForAnHourAtMost() throws {
        #expect(try code(ServicePaymentFixtures.code.setting("show_for", to: .int(1_000_000))).showFor == 3600)
    }
    
    @Test
    func aCodeForEverythingOpenHasNoBalance() throws {
        let valid = ServicePaymentFixtures.code
        #expect(try code(valid.setting("open", to: nil).setting("after", to: nil)).balance == nil)
        #expect(try code(valid.setting("open", to: .null).setting("after", to: .null)).balance == nil)
        #expect(try code(valid.setting("open", to: .int(121_001)).setting("after", to: .int(1))).balance == .init(open: 121_001, after: 1))
    }
    
    @Test(arguments: [(Int64?.some(200_000), Int64?.none), (nil, 79000), (200_000, 79001), (200_000, 78999), (200_000, 200_000),
                      (121_000, 0), (121_000, nil), (100_000, -21000), (100_000, 21000), (0, 0)])
    func aBalanceThatDoesNotAddUpRefusesTheCode(open: Int64?, after: Int64?) {
        let answer = ServicePaymentFixtures.code.setting("open", to: open.map { .int($0) }).setting("after", to: after.map { .int($0) })
        #expect(throws: ServiceCardFormatError.self) { try code(answer) }
    }
    
    @Test
    func brokenCodes() {
        let valid = ServicePaymentFixtures.code
        let broken: [JSONValue] = [
            valid.setting("code", to: nil),
            valid.setting("code", to: .string("")),
            valid.setting("code", to: .string("0002\n0126")),
            valid.setting("code", to: .string(String(repeating: "0", count: 1025))),
            valid.setting("minor", to: nil),
            valid.setting("payee", to: nil),
            valid.setting("payee", "bank", to: nil),
            valid.setting("payee", "name", to: .string("pay@craft.example.org")),
            valid.setting("reference", to: nil),
            valid.setting("show_for", to: nil),
            valid.setting("show_for", to: .int(0))
        ]
        for value in broken {
            #expect(throws: ServiceCardFormatError.self, "\(value)") { try code(value) }
        }
    }
    
    // MARK: - Sheet
    
    @Test
    func readsASheet() throws {
        let sheet = try sheet(ServicePaymentFixtures.sheet)
        
        #expect(sheet.texts[.storeHintIOS] == "store_hint_ios {max}{time}{amount}")
        #expect(sheet.texts.text(.amountHint, .max, "R$ 10,00") == "amount_hint R$ 10,00{time}{amount}")
        #expect(sheet.formatted(minor: 121_000) == "R$\u{00A0}1.210,00")
        
        let app = try #require(sheet.apps.first)
        #expect(app.id == "app1")
        #expect(app.name == "Example Bank")
        #expect(app.logo != nil)
        #expect(app.darkLogo == nil)
        #expect(app.background == 0x0A1B2C)
        #expect(app.openFailedText == "Could not open")
        #expect(app.choice == nil)
        #expect(app.targets.map(\.id) == ["app1a"])
        #expect(app.targets.first?.links.map(\.absoluteString) == ["https://example.org/open/", "https://example.org/start"])
        #expect(app.targets.first?.storeURL?.absoluteString == "https://apps.apple.com/app/id123456789")
        
        let secondApp = try #require(sheet.apps.last)
        #expect(secondApp.choice == .init(title: "Which app?", message: "There are two", switchLabel: "Change"))
        #expect(secondApp.targets.map(\.id) == ["app1a", "app1b"])
    }
    
    @Test
    func aCurrencyWithoutCents() throws {
        let sheet = try sheet(ServicePaymentFixtures.sheet.setting("currency", to: .string("JPY")).setting("locale", to: .string("en-US")))
        #expect(sheet.formatted(minor: 1500) == "¥1,500")
    }
    
    /// A sheet in another language is never refused: the card's approval decides how amounts and times read.
    @Test
    func theCardsLanguageFormatsTheSheet() throws {
        let english = try sheet(ServicePaymentFixtures.sheet.setting("locale", to: .string("en-US")))
        #expect(english.formatted(minor: 121_000) == "R$1,210.00")
        
        let formatted = english.formatting(in: ServiceLocale("pt-BR"))
        #expect(formatted.formatted(minor: 121_000) == "R$\u{00A0}1.210,00")
        #expect(formatted.minor(from: "1.210,00") == english.minor(from: "1.210,00"))
        #expect(formatted.texts == english.texts)
        #expect(english.formatting(in: nil).formatted(minor: 121_000) == "R$1,210.00")
    }
    
    /// The keyboard follows the device, so both separators have to work in a sheet of any locale.
    @Test(arguments: [("1590,00", Int64?.some(159_000)), ("1590.0", 159_000), ("1.590,00", 159_000), ("1,590.00", 159_000), ("1.590", 159_000), ("1.234.567", 123_456_700),
                      ("5,", 500), (",50", 50), ("007", 700), ("1.2345", nil), ("1234.567", nil), ("1..50", nil), (".123", nil), ("-5", nil), ("5 0", nil), ("\u{0665}", nil),
                      ("99999999999999999999", nil)])
    func typedAmounts(text: String, minor: Int64?) throws {
        #expect(try sheet(ServicePaymentFixtures.sheet).minor(from: text) == minor)
    }
    
    @Test
    func aTypedAmountWithoutCents() throws {
        let sheet = try sheet(ServicePaymentFixtures.sheet.setting("currency", to: .string("JPY")))
        #expect(sheet.minor(from: "1.500") == 1500)
        #expect(sheet.minor(from: "15.0") == nil)
    }
    
    @Test
    func theCurrencySignIsMarked() throws {
        let amount = try sheet(ServicePaymentFixtures.sheet).attributed(minor: 159_000)
        #expect(amount.runs.filter { $0.numberSymbol == .currency }.map { String(amount[$0.range].characters) } == ["R$"])
    }
    
    @Test(arguments: [("Could not open it. Look for the app.", "Could not open it. "), ("The amount changed! Copy the new one.", "The amount changed! "), ("Copy the code first.", nil), ("", nil)])
    func theFirstSentenceIsBold(text: String, bold: String?) {
        let attributed = AttributedString.boldingFirstSentence(of: text)
        #expect(String(attributed.characters) == text)
        #expect(attributed.runs.first { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(attributed[$0.range].characters) } == bold)
    }
    
    @Test(arguments: [("The price is now R$\u{00A0}590,00, not R$\u{00A0}1.590,00.", ["R$\u{00A0}590,00", "R$\u{00A0}1.590,00"]), ("Paid (5,00\u{00A0}€)", ["5,00\u{00A0}€"]),
                      ("Pay in $ at the studio", []), ("", [])])
    func anAmountIsBold(text: String, bold: [String]) {
        let attributed = AttributedString.boldingAmounts(in: text)
        #expect(String(attributed.characters) == text)
        #expect(attributed.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(attributed[$0.range].characters) } == bold)
    }
    
    @Test(arguments: [(UInt32(0xFFFFFF), UInt32(0xFFFFFF), 1.0), (0x000000, 0xFFFFFF, 21), (0xFFFFFF, 0x000000, 21), (0x767676, 0xFFFFFF, 4.54)])
    func theContrastOfTwoColors(color: UInt32, other: UInt32, contrast: Double) {
        #expect(abs(color.contrast(with: other) - contrast) < 0.01)
    }
    
    @Test(arguments: [(UInt32(0xFFFFFF), false), (0x000000, true), (0x0A1B2C, true), (0x757575, true), (0x767676, false), (0xCC0000, true), (0xFFCC00, false)])
    func whiteTextOnlyOnDarkBackgrounds(color: UInt32, isDark: Bool) {
        #expect(color.isDarkBackground == isDark)
    }
    
    @Test(arguments: ServicePaymentTexts.Key.allCases)
    func everyTextIsRequired(key: ServicePaymentTexts.Key) {
        let valid = ServicePaymentFixtures.sheet
        for broken in [nil, .string(""), .string(" "), .string(String(repeating: "a", count: 241))] as [JSONValue?] {
            #expect(throws: ServiceCardFormatError(field: key.rawValue)) { try sheet(valid.setting("texts", key.rawValue, to: broken)) }
        }
        #expect(throws: Never.self) { try sheet(valid.setting("texts", key.rawValue, to: .string(String(repeating: "a", count: 240)))) }
    }
    
    @Test
    func theTextForAnotherChosenAmountIsOptional() throws {
        let valid = ServicePaymentFixtures.sheet
        #expect(try sheet(valid).texts.selectedOther == nil)
        #expect(try sheet(valid.setting("texts", "selected_other", to: .null)).texts.selectedOther == nil)
        #expect(try sheet(valid.setting("texts", "selected_other", to: .string("Another amount"))).texts.selectedOther == "Another amount")
        for broken in [JSONValue.string(""), .string(" "), .string(String(repeating: "a", count: 241)), .int(1)] {
            #expect(throws: ServiceCardFormatError(field: "selected_other")) { try sheet(valid.setting("texts", "selected_other", to: broken)) }
        }
    }
    
    @Test
    func theTextsOfTheContract() {
        #expect(ServicePaymentTexts.Key.allCases.map(\.rawValue) == [
            "title", "choose", "choose_loading", "updated", "amount_title", "amount_title_short", "amount_hint", "amount_too_high", "continue",
            "pay_label", "payee_label", "balance_label", "after_label", "after_note",
            "step_copy", "copy", "copying", "copied", "copy_again", "copy_failed", "show_code", "hide_code",
            "hold_to_copy", "changed", "copy_first", "step_open", "paste", "paste_after_manual_copy", "check", "after", "last_opened", "store_ios",
            "store_android", "store_hint_ios", "other_device", "other_device_detail", "scan", "return_title", "return_bar", "return_amount_label",
            "return_text", "return_text_manual", "send_receipt", "not_paid", "expired", "new_code", "unavailable_title", "unavailable_text", "retry",
            "open_portal", "back", "close", "cancel"
        ])
    }
    
    @Test
    func brokenSheets() {
        let valid = ServicePaymentFixtures.sheet
        let broken: [JSONValue] = [
            valid.setting("v", to: .int(2)),
            valid.setting("locale", to: nil),
            valid.setting("locale", to: .string("pt_BR@currency=USD")),
            valid.setting("currency", to: .string("brl")),
            valid.setting("currency", to: .string("BRLX")),
            valid.setting("texts", to: nil),
            valid.setting("apps", to: .array([ServicePaymentFixtures.app, ServicePaymentFixtures.app])),
            valid.setting("apps", to: .array((0..<9).map { ServicePaymentFixtures.app.setting("id", to: .string("app\($0)")) }))
        ]
        for value in broken {
            #expect(throws: ServiceCardFormatError.self) { try sheet(value) }
        }
    }
    
    @Test
    func brokenApps() {
        let app = ServicePaymentFixtures.app
        let twoTargets = ServicePaymentFixtures.appWithTwoTargets
        let target = ServicePaymentFixtures.target
        let broken: [JSONValue] = [
            app.setting("id", to: .string("a/b")),
            app.setting("id", to: nil),
            app.setting("name", to: .string(" ")),
            app.setting("background", to: .string("red")),
            app.setting("background", to: .string("#+12345")),
            app.setting("failed_ios", to: nil),
            app.setting("targets", to: .array([])),
            app.setting("targets", to: .array([target, target])),
            app.setting("targets", to: .array([target, ServicePaymentFixtures.storeTarget, target.setting("id", to: .string("app1c"))])),
            twoTargets.setting("choose", to: nil),
            twoTargets.setting("choose", "message_ios", to: nil)
        ]
        for value in broken {
            #expect(throws: ServiceCardFormatError.self, "\(value)") { try sheet(ServicePaymentFixtures.sheet.setting("apps", to: .array([value]))) }
        }
    }
    
    @Test(arguments: ["http://example.org/open", "example://open", "https://example.org/open?code=1", "https://example.org/open#1", "https://sam@example.org/open",
                      "https://example.org:pass@evil.example/", "itms-apps://apps.apple.com/app/id1", "javascript:alert(1)", "", "https://"])
    func aBrokenLinkRefusesTheSheet(link: String) {
        #expect(throws: ServiceCardFormatError.self) { try sheet(target: ServicePaymentFixtures.target.setting("ios_links", to: .array([.string(link)]))) }
    }
    
    @Test
    func theAppStoreIsOpenedByNumber() {
        for identifier in ["", "id123", "123/../evil", "١٢٣", "1234567890123456"] {
            #expect(throws: ServiceCardFormatError.self) { try sheet(target: ServicePaymentFixtures.target.setting("app_store", to: .string(identifier))) }
        }
        #expect(throws: ServiceCardFormatError.self) { try sheet(target: ServicePaymentFixtures.target.setting("app_store", to: .int(123_456_789))) }
    }
    
    @Test
    func aBlankDetailOfATargetIsLeftOut() throws {
        #expect(try target(ServicePaymentFixtures.target).detail == "For people")
        #expect(try target(ServicePaymentFixtures.target.setting("detail", to: .string(" "))).detail == nil)
    }
    
    @Test
    func aTargetNeedsSomethingToOpen() {
        let target = ServicePaymentFixtures.target
        #expect(throws: Never.self) { try sheet(target: target.setting("app_store", to: nil)) }
        #expect(throws: ServiceCardFormatError.self) { try sheet(target: target.setting("app_store", to: nil).setting("ios_links", to: .array([]))) }
        let links = (0..<4).map { JSONValue.string("https://example.org/\($0)") }
        #expect(throws: ServiceCardFormatError.self) { try sheet(target: target.setting("ios_links", to: .array(links))) }
    }
    
    // MARK: - Logo
    
    @Test
    func aLogo() async throws {
        let image = try #require(await ServicePaymentLogo(base64: ServicePaymentFixtures.png)?.image())
        #expect(image.width == 1)
    }
    
    @Test
    func anUnusableLogoLeavesTheName() throws {
        let gif = Data("GIF89a".utf8).base64EncodedString()
        let large = (Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 40 * 1024)).base64EncodedString()
        for logo in ["", "not base64", gif, large] {
            let app = ServicePaymentFixtures.app.setting("logo", to: .string(logo))
            let sheet = try sheet(ServicePaymentFixtures.sheet.setting("apps", to: .array([app])))
            #expect(sheet.apps.first?.logo == nil)
        }
    }
    
    @Test
    func aLogoThatCannotBeDrawn() async throws {
        let wide = try #require(ServicePaymentLogo(base64: ServicePaymentFixtures.widePNG))
        #expect(await wide.image() == nil)
        
        let data = try #require(Data(base64Encoded: ServicePaymentFixtures.png))
        let truncated = try #require(ServicePaymentLogo(base64: data.prefix(12).base64EncodedString()))
        #expect(await truncated.image() == nil)
    }
    
    // MARK: - Opening an app
    
    @Test
    func opensLinksInOrder() async throws {
        let opener = ServiceURLOpenerMock()
        opener.openUniversalLinksOnlyClosure = { url, _ in url.path() == "/start" }
        let target = try target(ServicePaymentFixtures.target)
        
        #expect(await ServicePaymentAppLauncher(opener: opener).open(target) == .openedApp)
        #expect(opener.openUniversalLinksOnlyReceivedInvocations.map(\.url.absoluteString) == ["https://example.org/open/", "https://example.org/start"])
        #expect(opener.openUniversalLinksOnlyReceivedInvocations.map(\.universalLinksOnly) == [true, true])
    }
    
    @Test
    func aFailedLaunchDoesNotOpenTheStore() async throws {
        let opener = ServiceURLOpenerMock()
        opener.openUniversalLinksOnlyReturnValue = false
        
        #expect(try await ServicePaymentAppLauncher(opener: opener).open(target(ServicePaymentFixtures.target)) == .failed)
        #expect(opener.openUniversalLinksOnlyCallsCount == 2)
    }
    
    @Test
    func anAppWithoutLinksOpensItsStorePage() async throws {
        let opener = ServiceURLOpenerMock()
        opener.openUniversalLinksOnlyReturnValue = true
        
        #expect(try await ServicePaymentAppLauncher(opener: opener).open(target(ServicePaymentFixtures.storeTarget)) == .openedStore)
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url.absoluteString == "https://apps.apple.com/app/id987654321")
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.universalLinksOnly == false)
    }
    
    // MARK: - Pasteboard
    
    @Test
    func aCodeCopiedBeforeTheAppWasClosedIsRemovedToo() {
        let system = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: system.name) }
        
        #expect(ServicePaymentPasteboard(pasteboard: system).copy(ServiceSecret("PAY 0000"), expirationDate: .now + 60))
        #expect(system.string == "PAY 0000")
        ServicePaymentPasteboard(pasteboard: system).clear()
        #expect(!system.hasStrings)
    }
    
    @Test
    func whatWasCopiedAfterTheCodeStays() {
        let system = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: system.name) }
        
        let pasteboard = ServicePaymentPasteboard(pasteboard: system)
        #expect(pasteboard.copy(ServiceSecret("PAY 0000"), expirationDate: .now + 60))
        system.string = "Something else"
        pasteboard.clear()
        #expect(system.string == "Something else")
    }
    
    // MARK: - Private
    
    @discardableResult
    private func payment(_ value: JSONValue) throws -> ServicePayment {
        try ServicePayment(ServiceCardObject(value, field: "answer"))
    }
    
    @discardableResult
    private func code(_ value: JSONValue) throws -> ServicePaymentCode {
        try ServicePaymentCode(ServiceCardObject(value, field: "answer"))
    }
    
    @discardableResult
    private func sheet(_ value: JSONValue) throws -> ServicePaymentSheet {
        try ServicePaymentSheet(ServiceCardObject(value, field: "answer"))
    }
    
    @discardableResult
    private func sheet(target: JSONValue) throws -> ServicePaymentSheet {
        try sheet(ServicePaymentFixtures.sheet.setting("apps", to: .array([ServicePaymentFixtures.app.setting("targets", to: .array([target]))])))
    }
    
    private func target(_ value: JSONValue) throws -> ServicePaymentTarget {
        try #require(sheet(target: value).apps.first?.targets.first)
    }
}
