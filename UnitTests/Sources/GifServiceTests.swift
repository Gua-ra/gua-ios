//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import Testing

final class GifServiceTests {
    @Test
    func readsEverythingTheHomeserverDescribes() throws {
        let service = try #require(self.service(["search_placeholder": .object(["en": .string("Search GIFs"), "pt-BR": .string("Buscar GIFs")]),
                                                 "attribution": .object(["text": .string("GIFs by Gua"), "url": .string("https://gifs.example.org/about")])]))
        
        #expect(service.baseURL.absoluteString == "https://gifs.example.org/v1/")
        #expect(service.info.id == "gua")
        #expect(service.info.name == "Gua")
        #expect(service.info.searchPlaceholder == "Search GIFs")
        #expect(service.info.attribution == .init(text: "GIFs by Gua", url: "https://gifs.example.org/about"))
        #expect(service.info.allows("https://gifs.example.org/v1/gifs/search"))
        #expect(service.info.allows("https://media.example.org/m/a/hd.webp"))
        #expect(!service.info.allows("https://example.org/m/a/hd.webp"))
    }
    
    @Test
    func optionalFieldsCanBeLeftOut() throws {
        let service = try #require(self.service())
        #expect(service.info.searchPlaceholder == nil)
        #expect(service.info.attribution == nil)
        
        let nulls = try #require(self.service(["search_placeholder": .null, "attribution": .null]))
        #expect(nulls.info == service.info)
        
        let withoutURL = try #require(self.service(["attribution": .object(["text": .string("GIFs by Gua"), "url": .null])]))
        #expect(withoutURL.info.attribution == .init(text: "GIFs by Gua", url: nil))
    }
    
    @Test
    func fieldsOfANewerServiceAreIgnored() {
        #expect(service(["another": .object(["a": .int(1)])]) != nil)
    }
    
    @Test
    func withoutTheKeyThereIsNoService() {
        for file in ["", "<html>", "[]", "{}", #"{"m.homeserver":{"base_url":"https://matrix.example.org"}}"#,
                     #"{"global.gua.gif_service":null}"#, #"{"global.gua.gif_service":"https://gifs.example.org"}"#, #"{"global.gua.gif_service":[]}"#] {
            #expect(GifService(wellKnown: Data(file.utf8), language: "en") == nil, "\(file)")
        }
    }
    
    @Test(arguments: ["v", "id", "name", "base_url", "media_hosts"])
    func requiredFieldsCannotBeLeftOut(field: String) {
        #expect(service([field: nil]) == nil)
        #expect(service([field: .null]) == nil)
        #expect(service([field: .object([:])]) == nil)
    }
    
    @Test
    func onlyVersionOneIsKnown() {
        for version: JSONValue in [.int(0), .int(2), .string("1"), .bool(true), .double(1.5)] {
            #expect(service(["v": version]) == nil, "\(version)")
        }
    }
    
    @Test
    func idsAreCheckedAndKlipyIsReserved() {
        for id in ["g", "0", "a.b_c-d", String(repeating: "a", count: 32)] {
            #expect(service(["id": .string(id)])?.info.id == id, "\(id)")
        }
        for id in ["", "klipy", "Gua", ".gua", "-gua", "gu a", "gua/x", "gúa", "gua\n", String(repeating: "a", count: 33)] {
            #expect(service(["id": .string(id)]) == nil, "\(id)")
        }
    }
    
    @Test
    func namesHoldUpToFortyCharacters() {
        #expect(service(["name": .string(String(repeating: "é", count: 40))]) != nil)
        for name in ["", "  ", String(repeating: "a", count: 41)] {
            #expect(service(["name": .string(name)]) == nil, "\(name)")
        }
    }
    
    @Test
    func theBaseURLGetsItsFinalSlash() {
        #expect(service(["base_url": .string("https://gifs.example.org/v1")])?.baseURL.absoluteString == "https://gifs.example.org/v1/")
        #expect(service(["base_url": .string("https://gifs.example.org")])?.baseURL.absoluteString == "https://gifs.example.org/")
        #expect(service(["base_url": .string("https://gifs.example.org:8443/v1/")])?.info.allows("https://gifs.example.org:8443/v1/gifs/search") == true)
    }
    
    @Test
    func theBaseURLIsSecureAndPlain() {
        for url in ["", "gifs.example.org/v1/", "/v1/", "http://gifs.example.org/v1/", "ftp://gifs.example.org/", "https:///v1/",
                    "https://user@gifs.example.org/v1/", "https://user:secret@gifs.example.org/v1/", "https://@gifs.example.org/v1/",
                    "https://gifs.example.org/v1/?a=b", "https://gifs.example.org/v1/?", "https://gifs.example.org/v1/#a", "https://gifs.example.org/v1/#",
                    "https://gifs.example.org:0/", "https://gifs.example.org:70000/", "https://gifs example.org/", "https://*.example.org/"] {
            #expect(service(["base_url": .string(url)]) == nil, "\(url)")
        }
    }
    
    @Test
    func mediaHostsAreOneToFourExactNames() {
        for hosts in [["a.example.org"], ["a.example.org:8443"], ["A.example.org", "b.example.org", "c.example.org", "d.example.org"]] {
            #expect(service(["media_hosts": .array(hosts.map(JSONValue.string))]) != nil, "\(hosts)")
        }
        for hosts in [[], ["a.org", "b.org", "c.org", "d.org", "e.org"], ["*.example.org"], ["https://a.example.org"], ["a.example.org/"], ["a.example.org", ""],
                      ["a.example.org:"], ["a.example.org:0"], ["a.example.org:99999"], ["a.example.org:https"], ["a..example.org"], ["a.example.org."],
                      ["-a.example.org"], ["user@a.example.org"], [" a.example.org"], ["a.example.org\n"], ["á.example.org"]] {
            #expect(service(["media_hosts": .array(hosts.map(JSONValue.string))]) == nil, "\(hosts)")
        }
        #expect(service(["media_hosts": .string("a.example.org")]) == nil)
        #expect(service(["media_hosts": .array([.string("a.example.org"), .int(1)])]) == nil)
    }
    
    @Test
    func hostsMatchTheirNameAndPortOnly() throws {
        let info = try #require(service(["media_hosts": .array([.string("A.example.org"), .string("b.example.org:8443")])])).info
        
        for url: URL in ["https://a.example.org/x", "https://A.EXAMPLE.org:443/x", "https://b.example.org:8443/x"] {
            #expect(info.allows(url), "\(url)")
        }
        for url: URL in ["http://a.example.org/x", "https://a.example.org:8443/x", "https://b.example.org/x", "https://x.a.example.org/x",
                         "https://a.example.org.evil.com/x", "https://evil.com/a.example.org", "https://a.example.org@evil.com/x", "data:image/webp;base64,AAAA"] {
            #expect(!info.allows(url), "\(url)")
        }
    }
    
    @Test
    func onlyDebugBuildsTakeHTTPAndOnlyFromThisComputer() {
        for url in ["http://localhost:8080/v1/", "http://127.0.0.1:8080/v1/", "http://[::1]:8080/v1/", "http://10.0.2.2:8080/v1/"] {
            #expect(service(["base_url": .string(url)], allowsLocalHTTP: true)?.baseURL.absoluteString == url, "\(url)")
            #expect(service(["base_url": .string(url)], allowsLocalHTTP: false) == nil, "\(url)")
        }
        for url in ["http://gifs.example.org/v1/", "http://localhost.example.org/v1/", "http://10.0.2.3/v1/", "http://192.168.0.2/v1/"] {
            #expect(service(["base_url": .string(url)], allowsLocalHTTP: true) == nil, "\(url)")
        }
        #expect(GifHost.isSchemeAllowed(of: "http://[::1]:8080/m/a/hd.webp", allowsLocalHTTP: true))
        #expect(!GifHost.isSchemeAllowed(of: "http://localhost:8080/m/a/hd.webp", allowsLocalHTTP: false))
        #expect(GifHost("[::1]:8080")?.matches("http://[::1]:8080/m/a/hd.webp") == true)
    }
    
    @Test
    func thePlaceholderIsForTheExactTagThenTheLanguage() {
        let placeholders: JSONValue = .object(["en": .string("Search GIFs"), "pt": .string("Procurar GIF"), "pt-BR": .string("Buscar GIFs")])
        
        #expect(service(["search_placeholder": placeholders], language: "pt-BR")?.info.searchPlaceholder == "Buscar GIFs")
        #expect(service(["search_placeholder": placeholders], language: "pt-PT")?.info.searchPlaceholder == "Procurar GIF")
        #expect(service(["search_placeholder": placeholders], language: "en-CA")?.info.searchPlaceholder == "Search GIFs")
        #expect(service(["search_placeholder": placeholders], language: "fr")?.info.id == "gua")
        #expect(service(["search_placeholder": placeholders], language: "fr")?.info.searchPlaceholder == nil)
        
        let blank: JSONValue = .object(["en": .string(" "), "pt": .string("Procurar GIF"), "pt-BR": .string("")])
        #expect(service(["search_placeholder": blank], language: "pt-BR")?.info.searchPlaceholder == "Procurar GIF")
        #expect(service(["search_placeholder": blank], language: "en")?.info.id == "gua")
        #expect(service(["search_placeholder": blank], language: "en")?.info.searchPlaceholder == nil)
    }
    
    @Test
    func anInvalidPlaceholderRefusesTheService() {
        for placeholder: JSONValue in [.string("Search GIFs"), .array([]), .object(["en": .int(1)])] {
            #expect(service(["search_placeholder": placeholder]) == nil, "\(placeholder)")
        }
    }
    
    @Test
    func anInvalidAttributionRefusesTheService() {
        #expect(service(["attribution": .object(["text": .string(String(repeating: "a", count: 80))])]) != nil)
        
        let invalid: [JSONValue] = [.string("GIFs by Gua"), .object([:]), .object(["text": .string("")]), .object(["text": .int(1)]),
                                    .object(["text": .string(String(repeating: "a", count: 81))]),
                                    .object(["text": .string("GIFs by Gua"), "url": .string("http://gifs.example.org/about")]),
                                    .object(["text": .string("GIFs by Gua"), "url": .string("javascript:alert(1)")]),
                                    .object(["text": .string("GIFs by Gua"), "url": .string("about")]),
                                    .object(["text": .string("GIFs by Gua"), "url": .int(1)])]
        for attribution in invalid {
            #expect(service(["attribution": attribution]) == nil, "\(attribution)")
        }
        // Local HTTP is for the service itself, not for a link opened in the browser.
        let localLink: JSONValue = .object(["text": .string("GIFs by Gua"), "url": .string("http://localhost:8080/about")])
        #expect(service(["attribution": localLink], allowsLocalHTTP: true) == nil)
    }
    
    /// The smallest valid service, with `changes` to its fields. A `nil` leaves the field out.
    private func service(_ changes: [String: JSONValue?] = [:], language: String = "en", allowsLocalHTTP: Bool = false) -> GifService? {
        var fields: [String: JSONValue] = ["v": .int(1),
                                           "id": .string("gua"),
                                           "name": .string("Gua"),
                                           "base_url": .string("https://gifs.example.org/v1/"),
                                           "media_hosts": .array([.string("media.example.org")])]
        for (field, value) in changes {
            fields[field] = value
        }
        let file: JSONValue = .object(["m.homeserver": .object(["base_url": .string("https://matrix.example.org")]), GifService.wellKnownKey: .object(fields)])
        return GifService(wellKnown: Data(file.jsonString.utf8), language: language, allowsLocalHTTP: allowsLocalHTTP)
    }
}
