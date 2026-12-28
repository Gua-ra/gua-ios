//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import Testing

final class GuaGifProviderTests {
    private static let page = """
    {"result":true,"data":{"current_page":2,"per_page":30,"has_next":true,"data":[
      \(item("g1", source: #"{"credit":"Gua","licence":"LicenseRef-Gua-Made","licence_url":null,"page_url":null,"attribution_required":false}"#)),
      \(item("g2", source: #"{"credit":"Example Studio","licence":"CC-BY-4.0","licence_url":null,"page_url":null,"attribution_required":true}"#)),
      \(item("g3", source: #"{"credit":"","licence":"CC-BY-4.0","attribution_required":true}"#)),
      \(item("g4", host: "evil.example.com", source: "null")),
      \(item("g6", source: #"{"credit":"Example Studio","licence":" ","attribution_required":true}"#)),
      {"slug":"g5"}
    ]}}
    """
    
    init() {
        StickersHTTPStub.reset()
    }
    
    @Test
    func whatIsSearchedIsOnlyInTheBody() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/search", body: Self.page)
        
        _ = try await makeProvider().search("oi + tchau", page: 2).get()
        
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://gifs.example.org/v1/gifs/search")
        #expect(StickersHTTPStub.bodies == [#"{"locale":"pt-BR","page":2,"per_page":30,"q":"oi + tchau"}"#])
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }
    
    @Test
    func everyCallIsAPostWithItsDocumentedBody() async throws {
        for path in ["trending", "category", "items"] {
            StickersHTTPStub.respond(path: "/v1/gifs/\(path)", body: Self.page)
        }
        StickersHTTPStub.respond(path: "/v1/gifs/categories", body: #"{"result":true,"data":[]}"#)
        let provider = try makeProvider()
        
        _ = try await provider.trending(page: 1).get()
        _ = try await provider.category(id: "greetings", page: 3).get()
        _ = try await provider.items(ids: ["g1", "g2"]).get()
        _ = try await provider.categories().get()
        
        #expect(StickersHTTPStub.requests.map(\.httpMethod) == ["POST", "POST", "POST", "POST"])
        #expect(StickersHTTPStub.requests.map { $0.url?.absoluteString } == ["https://gifs.example.org/v1/gifs/trending",
                                                                             "https://gifs.example.org/v1/gifs/category",
                                                                             "https://gifs.example.org/v1/gifs/items",
                                                                             "https://gifs.example.org/v1/gifs/categories"])
        #expect(StickersHTTPStub.bodies == [#"{"locale":"pt-BR","page":1,"per_page":30}"#,
                                            #"{"id":"greetings","locale":"pt-BR","page":3,"per_page":30}"#,
                                            #"{"locale":"pt-BR","slugs":["g1","g2"]}"#,
                                            #"{"locale":"pt-BR"}"#])
    }
    
    @Test
    func itemsKeepTheirCreditAndTheOnesThatCannotBeCreditedAreLeftOut() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/trending", body: Self.page)
        
        let page = try await makeProvider().trending(page: 2).get()
        
        #expect(page.page == 2)
        #expect(page.hasNext)
        #expect(page.items.map(\.id) == ["g1", "g2"])
        #expect(page.items.map(\.credit) == [nil, GifCredit(author: "Example Studio", licence: "CC-BY-4.0")])
        #expect(page.items.map { $0.sendChoice?.creditedBody } == [nil, "g2 (Example Studio, CC-BY-4.0)"])
        #expect(page.items.first?.sendChoice?.animated.url.absoluteString == "https://media.example.org/m/g1/hd.webp")
    }
    
    @Test
    func itemsStayInTheOrderOfTheAnswer() async throws {
        // A replaced file is asked for by its old slug and can come back under the new one.
        StickersHTTPStub.respond(path: "/v1/gifs/items", body: #"{"result":true,"data":{"data":[\#(Self.item("g9")),\#(Self.item("g1"))]}}"#)
        
        let items = try await makeProvider().items(ids: ["g-old", "g1"]).get()
        
        #expect(items.map(\.id) == ["g9", "g1"])
    }
    
    @Test
    func nothingIsRequestedForNoItemsAndNeverForMoreThanAHundred() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/items", body: Self.page)
        let provider = try makeProvider()
        
        #expect(try await provider.items(ids: []).get().isEmpty)
        #expect(StickersHTTPStub.requests.isEmpty)
        
        _ = try await provider.items(ids: (0..<120).map { "g\($0)" }).get()
        let slugs = JSONValue(jsonString: StickersHTTPStub.bodies.first)?.objectValue?["slugs"]?.arrayValue
        #expect(slugs?.count == 100)
        #expect(slugs?.last == .string("g99"))
    }
    
    @Test
    func aLongSearchIsCutToWhatTheServiceTakes() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/search", body: Self.page)
        let provider = try makeProvider()
        
        _ = try await provider.search(String(repeating: "a", count: 300), page: 1).get()
        _ = try await provider.search(String(repeating: "👨‍👩‍👧‍👦", count: 300), page: 1).get()
        
        let queries = StickersHTTPStub.bodies.compactMap { JSONValue(jsonString: $0)?.objectValue?["q"]?.stringValue }
        #expect(queries == [String(repeating: "a", count: 200), String(repeating: "👨‍👩‍👧‍👦", count: 18)])
    }
    
    @Test
    func categoriesKeepTheirOrderWithOrWithoutAPicture() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/categories", body: """
        {"result":true,"data":[{"id":"greetings","title":"Saudações","cover":\(Self.item("g1"))},{"id":"love","title":"Amor","cover":{}},
                               {"id":"laughing","title":"Risadas"},{"id":"","title":"x"},{"id":"y"}]}
        """)
        
        let categories = try await makeProvider().categories().get()
        
        #expect(categories.map(\.id) == ["greetings", "love", "laughing"])
        #expect(categories.map(\.title) == ["Saudações", "Amor", "Risadas"])
        #expect(categories.map(\.cover?.id) == ["g1", nil, nil])
    }
    
    @Test
    func errorsAndBadBodiesFail() async throws {
        StickersHTTPStub.respond(path: "/v1/gifs/trending", status: 429, body: #"{"result":false,"error":"rate_limited"}"#, headers: ["Retry-After": "5"])
        guard case .failure(.server(status: 429)) = try await makeProvider().trending(page: 1) else {
            Issue.record("Expected the server error")
            return
        }
        
        StickersHTTPStub.respond(path: "/v1/gifs/trending", body: "<html>")
        StickersHTTPStub.respond(path: "/v1/gifs/categories", body: "<html>")
        guard case .failure(.decoding) = try await makeProvider().trending(page: 1), case .failure(.decoding) = try await makeProvider().categories() else {
            Issue.record("Expected decoding errors")
            return
        }
    }
    
    @Test
    func mediaIsOnlyFetchedFromTheHostsOfTheService() async throws {
        StickersHTTPStub.respond(path: "/m/g1/hd.webp", body: "webp")
        let provider = try makeProvider()
        
        #expect(try await provider.data(from: "https://media.example.org/m/g1/hd.webp").get() == Data("webp".utf8))
        guard case .failure(.disallowedURL) = await provider.data(from: "https://static.klipy.com/m/g1/hd.webp") else {
            Issue.record("Expected the host to be refused")
            return
        }
        #expect(StickersHTTPStub.requests.map(\.httpMethod) == ["GET"])
    }
    
    @Test
    func answersOverTenMegabytesAreStopped() async throws {
        let body = Data(count: GifSender.maxDownloadSize)
        StickersHTTPStub.respond(path: "/m/g1/hd.webp", response: .init(body: body))
        StickersHTTPStub.respond(path: "/m/g2/hd.webp", response: .init(body: body + [0]))
        StickersHTTPStub.respond(path: "/m/g3/hd.webp", response: .init(headers: ["Content-Length": "10000001"]))
        let provider = try makeProvider()
        
        #expect(try await provider.data(from: "https://media.example.org/m/g1/hd.webp").get().count == body.count)
        for slug in ["g2", "g3"] {
            let url = try #require(URL(string: "https://media.example.org/m/\(slug)/hd.webp"))
            guard case .failure(.tooLarge) = await provider.data(from: url) else {
                Issue.record("Expected \(slug) to be refused")
                return
            }
        }
    }
    
    private func makeProvider() throws -> GuaGifProvider {
        let file = #"{"global.gua.gif_service":{"v":1,"id":"gua","name":"Gua","base_url":"https://gifs.example.org/v1/","media_hosts":["media.example.org"]}}"#
        return try GuaGifProvider(service: #require(GifService(wellKnown: Data(file.utf8), language: "en")),
                                  locale: "pt-BR",
                                  sessionConfiguration: StickersHTTPStub.sessionConfiguration())
    }
    
    private static func item(_ slug: String, host: String = "media.example.org", source: String = "null") -> String {
        """
        {"slug":"\(slug)","title":"\(slug)","type":"gif","source":\(source),
         "file":{"hd":{"webp":{"url":"https://\(host)/m/\(slug)/hd.webp","width":480,"height":480,"size":301223},
                       "jpg":{"url":"https://\(host)/m/\(slug)/hd.jpg","width":480,"height":480,"size":20111}},"md":{},"sm":{},"xs":{}}}
        """
    }
}
