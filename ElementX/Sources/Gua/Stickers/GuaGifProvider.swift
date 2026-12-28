//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// The GIF service of the user's homeserver. Every call is a POST, so nothing typed or picked is ever part of a URL.
final nonisolated class GuaGifProvider: GifProvider {
    static let pageSize = 30
    static let maxQueryLength = 200
    static let maxItems = 100
    
    let info: GifProviderInfo
    
    private let baseURL: URL
    private let locale: String
    private let client: GifHTTPClient
    
    init(service: GifService, locale: String, sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        info = service.info
        baseURL = service.baseURL
        self.locale = locale
        client = GifHTTPClient(sessionConfiguration: sessionConfiguration, isAllowed: service.info.allows)
    }
    
    func search(_ query: String, page: Int) async -> Result<GifPage, GifProviderError> {
        await fetchPage("gifs/search", page: page, body: ["q": .string(Self.shortened(query))])
    }
    
    func trending(page: Int) async -> Result<GifPage, GifProviderError> {
        await fetchPage("gifs/trending", page: page)
    }
    
    func categories() async -> Result<[GifCategory], GifProviderError> {
        await post("gifs/categories").flatMap { GifResponse.categories(from: $0, provider: info) }
    }
    
    func category(id: String, page: Int) async -> Result<GifPage, GifProviderError> {
        await fetchPage("gifs/category", page: page, body: ["id": .string(id)])
    }
    
    func items(ids: [String]) async -> Result<[GifItem], GifProviderError> {
        guard !ids.isEmpty else { return .success([]) }
        return await post("gifs/items", body: ["slugs": .array(ids.prefix(Self.maxItems).map(JSONValue.string))]).flatMap { data in
            GifResponse.page(from: data, page: 1, provider: info).map(\.items)
        }
    }
    
    func data(from url: URL) async -> Result<Data, GifProviderError> {
        await client.data(for: URLRequest(url: url))
    }
    
    private func fetchPage(_ path: String, page: Int, body: [String: JSONValue] = [:]) async -> Result<GifPage, GifProviderError> {
        let paging: [String: JSONValue] = ["page": .int(Int64(page)), "per_page": .int(Int64(Self.pageSize))]
        return await post(path, body: body.merging(paging) { $1 }).flatMap { GifResponse.page(from: $0, page: page, provider: info) }
    }
    
    private func post(_ path: String, body: [String: JSONValue] = [:]) async -> Result<Data, GifProviderError> {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(JSONValue.object(body.merging(["locale": .string(locale)]) { $1 }).jsonString.utf8)
        return await client.data(for: request)
    }
    
    /// Services count characters differently and refuse a longer search, so this counts the most: an emoji can be several.
    private static func shortened(_ query: String) -> String {
        var query = String(query.prefix(maxQueryLength))
        while query.utf16.count > maxQueryLength {
            query.removeLast()
        }
        return query
    }
}
