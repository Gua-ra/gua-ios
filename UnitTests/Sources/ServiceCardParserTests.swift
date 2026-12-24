//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct ServiceCardParserTests {
    private let cardKey = ServiceCardParser.contentKey
    private let places = ServiceCardFixtures.content("places")
    private let confirmation = ServiceCardFixtures.content("confirmation")
    
    // MARK: - Shared cases
    
    @Test(arguments: ServiceCardFixtures.shared.cases)
    func sharedCase(fixture: ServiceCardFixtures.Case) {
        #expect((parse(fixture.content) != nil) == fixture.card)
        // Refused cards come from the cache the second time.
        #expect((parse(fixture.content) != nil) == fixture.card)
    }
    
    @Test(arguments: ServiceCardFixtures.shared.cases)
    func sharedCaseAsAnEdit(fixture: ServiceCardFixtures.Case) {
        let fallback = fixture.card ? ServiceCardFixtures.content("no title") : places
        let json = ServiceCardFixtures.editJSON(newContent: fixture.content, fallback: fallback)
        #expect((ServiceCardParser.parse(eventJSON: json) != nil) == fixture.card, "Only the new content of an edit counts.")
    }
    
    @Test(arguments: ServiceCardFixtures.texts.refused)
    func refusedText(text: String) {
        #expect(!ServiceCardText.isAllowed(text))
        #expect(parse(places.setting(cardKey, "note", to: .string(text))) == nil)
    }
    
    @Test(arguments: ServiceCardFixtures.texts.accepted)
    func acceptedText(text: String) {
        #expect(ServiceCardText.isAllowed(text))
        #expect(parse(places.setting(cardKey, "note", to: .string(text)))?.content.note == text.keepingAmountsTogether)
    }
    
    @Test
    func anIdentifierWithoutALongNumber() {
        // The shared case holds a long number too, which is refused on its own.
        #expect(!ServiceCardText.isAllowed("key a1b2c3d4-e5f6-a7b8-c9d0-e1f2a3b4c5d6"))
        #expect(!ServiceCardText.isAllowed("KEY A1B2C3D4-E5F6-A7B8-C9D0-E1F2A3B4C5D6"))
        #expect(ServiceCardText.isAllowed("key a1b2c3d4-e5f6-a7b8-c9d0"))
    }
    
    // MARK: - Fields
    
    @Test
    func readsEveryField() throws {
        let content = places
            .setting(cardKey, "status", to: .object(["tone": .string("attention"), "text": .string("Closes today"), "icon": .string("info")]))
            .setting(cardKey, "progress", to: .int(56))
            .setting(cardKey, "progress_text", to: .string("56% paid"))
            .setting(cardKey, "value", "detail", to: .string("of R$ 9,99"))
            .setting(cardKey, "rows", to: .array([.object(["label": .string("Adults"), "text": .string("R$ 2.760,00"), "detail": .string("open"),
                                                           "tone": .string("positive"), "separated": .bool(true)])]))
        let card = try #require(parse(content))
        
        #expect(card.service == "https://craft.example.org")
        #expect(card.ref == "pottery")
        #expect(card.replacement == .body)
        #expect(card.eyebrow == ServiceCard.Eyebrow(icon: .bell, text: "Places open"))
        #expect(card.pay == "https://craft.example.org/book/pottery")
        #expect(card.content.title == "Pottery class")
        #expect(card.content.caption == "Starts 15 March")
        #expect(card.content.value == .init(label: "All tickets", prefix: "R$", text: "4.350,00", detail: "of R$\u{00A0}9,99"))
        #expect(card.content.status == .init(tone: .attention, text: "Closes today", icon: .info))
        #expect(card.content.progress == 56)
        #expect(card.content.progressText == "56% paid")
        #expect(card.content.rows == [.init(label: "Adults", text: "R$\u{00A0}2.760,00", detail: "open", tone: .positive, isSeparated: true)])
    }
    
    @Test
    func unknownToneAndIconFallBack() throws {
        let content = places.setting(cardKey, "status", to: .object(["tone": .string("sparkling"), "text": .string("Open"), "icon": .string("star")]))
        #expect(try #require(parse(content)).content.status == .init(tone: .neutral, text: "Open", icon: nil))
    }
    
    @Test
    func nullReadsAsMissing() throws {
        let card = try #require(parse(places.setting(cardKey, "ref", to: .null).setting(cardKey, "pay", to: .null)))
        #expect(card.ref == nil)
        #expect(card.pay == nil)
    }
    
    @Test(arguments: ["title", "caption", "value", "status", "progress", "progress_text", "rows", "note", "eyebrow", "ref", "pay", "service", "replaces", "v"])
    func aFieldOfAnotherTypeRefusesTheCard(field: String) {
        let wrongValues: [JSONValue] = [.bool(true), .object(["a": .array([])]), .array([.null]), .double(1.5)]
        for value in wrongValues {
            #expect(parse(places.setting(cardKey, field, to: value)) == nil, "\(value)")
        }
    }
    
    @Test(arguments: [0, 99])
    func progressLimits(progress: Int64) {
        #expect(parse(places.setting(cardKey, "progress", to: .int(progress)))?.content.progress == Int(progress))
    }
    
    @Test(arguments: [-1, 100, Int64.max])
    func progressOutsideTheLimits(progress: Int64) {
        #expect(parse(places.setting(cardKey, "progress", to: .int(progress))) == nil)
    }
    
    @Test
    func anAmountNeedsToAppearExactly() {
        // The same text to a person and to Swift's ==, but other bytes.
        let content = places.setting("body", to: .string("All tickets: 4.350,00\u{0301} Adults: R$ 2.760,00 Children: R$ 1.590,0\u{200B}0"))
        #expect(parse(content) == nil)
    }
    
    @Test(arguments: [("Your place: R$ 9,99.", "Your place: R$\u{00A0}9,99."), ("9,99 € or 1 US$", "9,99\u{00A0}€ or 1 US$"), ("R$ 1,00 of R$ 2,00", "R$\u{00A0}1,00 of R$\u{00A0}2,00"),
                      ("R$", "R$"), ("$ ", "$ "), (" $ 5", " $\u{00A0}5"), ("Pay in R$ now", "Pay in R$ now"), ("5 of 9", "5 of 9"), ("", "")])
    func anAmountStaysInOneLine(text: String, expected: String) {
        #expect(text.keepingAmountsTogether == expected)
        #expect(String(AttributedString(text).keepingAmountsTogether.characters) == expected)
    }
    
    @Test(arguments: [("Check the name and a value", "Check the name and a\u{00A0}value"), ("I saw a b c", "I\u{00A0}saw a\u{00A0}b\u{00A0}c"), ("Part 1 of 22", "Part 1 of\u{00A0}22"), ("The app, or it", "The app, or\u{00A0}it"),
                      ("Plan B ", "Plan B "), ("a", "a"), ("", "")])
    func aShortWordStaysWithTheNext(text: String, expected: String) {
        #expect(text.keepingShortWordsWithTheNext == expected)
        #expect(String(AttributedString(text).keepingShortWordsWithTheNext.characters) == expected)
    }
    
    @Test(arguments: [("pt_BR", 1, "1º de dezembro"), ("pt_BR", 11, "11 de dezembro"), ("fr_FR", 1, "1er décembre"), ("en_US", 1, "December 1")])
    func aDayReadsAsInASentence(locale: String, day: Int, expected: String) throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12)))
        #expect(date.formattedServiceCardDay(now: date, locale: Locale(identifier: locale)) == expected)
        let nextYear = date.addingTimeInterval(370 * 24 * 60 * 60)
        #expect(date.formattedServiceCardDay(now: nextYear, locale: Locale(identifier: locale)) == expected + (locale == "pt_BR" ? " de 2026" : locale == "en_US" ? ", 2026" : " 2026"))
    }
    
    @Test
    func anAmountKeepsItsStyle() {
        var text = AttributedString("You get ")
        text.append(AttributedString("R$ 9,99", attributes: .init().inlinePresentationIntent(.stronglyEmphasized)))
        let bold = text.keepingAmountsTogether.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
        #expect(bold.map { String(text.keepingAmountsTogether[$0.range].characters) } == ["R$\u{00A0}9,99"])
    }
    
    @Test
    func anOutdatedCardOnlyKeepsItsAmounts() throws {
        let content = places
            .setting(cardKey, "value", "label", to: .string("All tickets · Adults and children"))
            .setting(cardKey, "status", to: .object(["tone": .string("attention"), "text": .string("Closes today")]))
            .setting(cardKey, "progress", to: .int(56))
            .setting(cardKey, "note", to: .string("Open until Friday"))
        let outdated = try #require(parse(content)).content.outdated
        
        #expect(outdated.title == "Pottery class")
        #expect(outdated.rows.map(\.label) == ["All tickets", "Adults", "Children"])
        #expect(outdated.rows.map(\.text) == ["R$\u{00A0}4.350,00", "R$\u{00A0}2.760,00", "R$\u{00A0}1.590,00"])
        #expect([outdated.caption, outdated.progressText, outdated.note] == [nil, nil, nil])
        #expect(outdated.value == nil)
        #expect(outdated.status == nil)
        #expect(outdated.progress == nil)
    }
    
    // MARK: - Service and links
    
    @Test(arguments: ["https://craft.example.org/", "https://craft.example.org?a", "https://craft.example.org#a", "https://a@craft.example.org",
                      "HTTPS://craft.example.org", "https://", "https://craft.example.org\\", "https://craft.example.org ", "craft.example.org", ""])
    func aServiceIsOnlyAnOrigin(service: String) {
        #expect(parse(places.setting(cardKey, "service", to: .string(service))) == nil)
    }
    
    @Test
    func anOriginThatOnlyStartsLikeTheServiceIsAnotherSite() {
        #expect(parse(places.setting(cardKey, "service", to: .string("https://craft.example.or"))) == nil)
        #expect(parse(places.setting(cardKey, "service", to: .string("https://craft.example.org:8443"))) == nil)
    }
    
    @Test(arguments: ["Look at https://other.example.org/", "Look at http://craft.example.org/", "evil://craft.example.org",
                      "https://craft.example.org.evil.example/", "https://craft.example.org@evil.example/"])
    func anAddressInTheTextOutsideTheService(text: String) {
        let body = places.objectValue?["body"]?.stringValue ?? ""
        #expect(parse(places.setting("body", to: .string(body + "\n" + text))) == nil)
        let html = places.objectValue?["formatted_body"]?.stringValue ?? ""
        #expect(parse(places.setting("formatted_body", to: .string(text + "<br>" + html))) == nil)
    }
    
    @Test(arguments: [("://", false), ("https://craft.example.org/", true), ("https://craft.example.org/https://", false)])
    func manyAddressesInOneWord(address: String, isCard: Bool) {
        let body = places.objectValue?["body"]?.stringValue ?? ""
        let word = String(repeating: address, count: 1000)
        #expect((parse(places.setting("body", to: .string(body + "\n" + word))) != nil) == isCard)
    }
    
    @Test
    func onlyUserMentionsMayLeaveTheService() {
        let html = confirmation.objectValue?["formatted_body"]?.stringValue ?? ""
        for target in ["#room:example.org", "!room:example.org", "!room:example.org/$event", "@sam:example.org/$event"] {
            let changed = html.replacingOccurrences(of: "https://matrix.to/#/@sam:example.org", with: "https://matrix.to/#/\(target)")
            #expect(parse(confirmation.setting("formatted_body", to: .string(changed))) == nil, "\(target)")
        }
        let encoded = html.replacingOccurrences(of: "https://matrix.to/#/@sam:example.org", with: "https://matrix.to/#/%40sam:example.org")
        #expect(parse(confirmation.setting("formatted_body", to: .string(encoded))) != nil)
    }
    
    // MARK: - Quote
    
    @Test
    func theQuoteLeavesTheTextBeforeIt() throws {
        let card = try #require(parse(confirmation))
        #expect(card.replacement == .quote(precedingHTML: "<a href=\"https://matrix.to/#/@sam:example.org\">@Sam</a>, I recorded the payment of R$ 1.550,00."))
    }
    
    @Test
    func onlyTheLastQuoteIsReplaced() throws {
        let html = confirmation.objectValue?["formatted_body"]?.stringValue ?? ""
        let card = try #require(parse(confirmation.setting("formatted_body", to: .string("<blockquote>Earlier</blockquote>" + html))))
        guard case .quote(let precedingHTML) = card.replacement else {
            Issue.record("The card should replace the quote.")
            return
        }
        #expect(precedingHTML.hasPrefix("<blockquote>Earlier</blockquote>"))
        #expect(!precedingHTML.contains("POTTERY"))
    }
    
    @Test
    func aQuoteInsideAnotherElementIsNotReplaced() {
        let link = "<a href=\"https://craft.example.org/class/pottery\">View place</a>"
        let quote = "<blockquote>POTTERY CLASS</blockquote>"
        for html in ["<div>\(quote)</div>\(link)", "<blockquote>\(quote)</blockquote>\(link)", "<div>Text\(quote)\(link)</div>"] {
            #expect(parse(confirmation.setting("formatted_body", to: .string(html))) == nil, "\(html)")
        }
        #expect(parse(confirmation.setting("formatted_body", to: .string(quote + " <br> " + link))) != nil)
        #expect(parse(confirmation.setting("formatted_body", to: .string(quote + "<ul><li></li></ul>" + link))) == nil, "An empty list still draws its bullet.")
    }
    
    // MARK: - Hostile events
    
    @Test
    func anUnknownFieldMayNest() {
        func nested(_ depth: Int) -> JSONValue {
            (0..<depth).reduce(.null) { value, _ in .array([value]) }
        }
        #expect(parse(places.setting(cardKey, "later", to: nested(20))) != nil)
        #expect(parse(places.setting(cardKey, "later", to: nested(40))) == nil)
    }
    
    @Test
    func deepJSONIsRefusedBeforeItIsDecoded() {
        let depth = 100_000
        let nested = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        #expect(ServiceCardParser.parse(eventJSON: "{\"content\":{\"global.gua.card\":\(nested)}}") == nil)
        #expect(ServiceCardParser.parse(eventJSON: "{\"content\":{\"global.gua.card\":{\"v\":1,\"x\":\(nested)}}}") == nil)
    }
    
    @Test(arguments: ["", "global.gua.card", "[\"global.gua.card\"]", "{\"content\":\"global.gua.card\"}", "{\"content\":{\"global.gua.card\":null}}",
                      "{\"content\":{\"msgtype\":\"m.text\",\"body\":1,\"global.gua.card\":{}}}", "{\"content\":{\"global.gua.card\":{\"v\":1}"])
    func brokenEvents(json: String) {
        #expect(ServiceCardParser.parse(eventJSON: json) == nil)
    }
    
    @Test(arguments: ["m.notice", "m.emote", "m.image"])
    func onlyTextMessagesHaveCards(type: String) {
        #expect(parse(places.setting("msgtype", to: .string(type))) == nil)
    }
    
    @Test
    func anEditWithoutACardHasNone() {
        let plain = JSONValue.object(["msgtype": .string("m.text"), "body": .string("Cancelled")])
        #expect(ServiceCardParser.parse(eventJSON: ServiceCardFixtures.editJSON(newContent: plain, fallback: places)) == nil)
    }
    
    // MARK: - Private
    
    private func parse(_ content: JSONValue) -> ServiceCard? {
        ServiceCardParser.parse(eventJSON: ServiceCardFixtures.eventJSON(content))
    }
}
