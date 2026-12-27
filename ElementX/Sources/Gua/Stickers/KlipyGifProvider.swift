//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// KLIPY's native API. With a proxy configured, requests reach KLIPY only through it.
final nonisolated class KlipyGifProvider: GifProvider {
    static let providerID = "klipy"
    static let apiHost = "api.klipy.com"
    static let pageSize = 30
    /// KLIPY's terms ask for this placeholder as it is, in every language.
    static let info = GifProviderInfo(id: providerID,
                                      name: "KLIPY",
                                      searchPlaceholder: "Search KLIPY",
                                      attribution: nil,
                                      allowedHosts: [.exact(name: apiHost, port: nil), .labelPrefix("static", domain: "klipy.com")])
    
    private let apiKey: String
    private let locale: String?
    private let client: GifHTTPClient
    
    var info: GifProviderInfo {
        Self.info
    }
    
    /// `nil` in a build without a key.
    init?(configuration: GifProviderConfiguration,
          locale: String? = KlipyGifProvider.locale(language: Bundle.guaAppLanguage, region: Locale.current.region?.identifier),
          sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        guard let apiKey = configuration.apiKey else { return nil }
        self.apiKey = apiKey
        self.locale = locale
        client = GifHTTPClient(proxy: configuration.proxy, sessionConfiguration: sessionConfiguration, isAllowed: Self.info.allows)
    }
    
    func search(_ query: String, page: Int) async -> Result<GifPage, GifProviderError> {
        await fetchPage(query: query, page: page)
    }
    
    func trending(page: Int) async -> Result<GifPage, GifProviderError> {
        await fetchPage(query: nil, page: page)
    }
    
    func categories() async -> Result<[GifCategory], GifProviderError> {
        .success([])
    }
    
    func category(id: String, page: Int) async -> Result<GifPage, GifProviderError> {
        .failure(.unavailable)
    }
    
    func items(ids: [String]) async -> Result<[GifItem], GifProviderError> {
        guard !ids.isEmpty else { return .success([]) }
        guard let url = Self.itemsURL(apiKey: apiKey, ids: ids) else { return .failure(.disallowedURL) }
        return await data(from: url).flatMap { data in
            GifResponse.page(from: data, page: 1, provider: info).map { page in
                let itemsByID = Dictionary(page.items.map { ($0.id, $0) }) { first, _ in first }
                return ids.compactMap { itemsByID[$0] }
            }
        }
    }
    
    func data(from url: URL) async -> Result<Data, GifProviderError> {
        await client.data(for: URLRequest(url: url))
    }
    
    static func searchURL(apiKey: String, query: String?, page: Int, locale: String?) -> URL? {
        let endpoint = query == nil ? "trending" : "search"
        var queryItems = [URLQueryItem]()
        if let query {
            queryItems.append(URLQueryItem(name: "q", value: query))
        }
        queryItems += [URLQueryItem(name: "page", value: String(page)),
                       URLQueryItem(name: "per_page", value: String(pageSize))]
        if let locale {
            queryItems.append(URLQueryItem(name: "locale", value: locale))
        }
        queryItems += [URLQueryItem(name: "content_filter", value: "medium"),
                       URLQueryItem(name: "format_filter", value: "webp,jpg")]
        return url(apiKey: apiKey, endpoint: endpoint, queryItems: queryItems)
    }
    
    /// KLIPY looks items up by slug, which is what `GifItem.id` holds.
    static func itemsURL(apiKey: String, ids: [String]) -> URL? {
        url(apiKey: apiKey, endpoint: "items", queryItems: [URLQueryItem(name: "slugs", value: ids.joined(separator: ","))])
    }
    
    /// KLIPY asks for the language with a country, as in `pt_BR`. The app's language decides, so that Portuguese on a phone
    /// in Canada does not ask for Canadian GIFs.
    static func locale(language: String, region: String?) -> String? {
        let language = Locale.Language(identifier: language)
        guard let code = language.languageCode?.identifier else { return nil }
        let country = [language.region?.identifier, region].compactMap { $0 }.first { $0.count == 2 && $0.allSatisfy(\.isLetter) }
        return country.map { "\(code)_\($0.uppercased())" } ?? code
    }
    
    private static func url(apiKey: String, endpoint: String, queryItems: [URLQueryItem]) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        guard let key = apiKey.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        
        var components = URLComponents()
        components.scheme = "https"
        components.host = apiHost
        components.percentEncodedPath = "/api/v1/\(key)/gifs/\(endpoint)"
        components.queryItems = queryItems
        // URLComponents leaves `+` as is, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
    
    private func fetchPage(query: String?, page: Int) async -> Result<GifPage, GifProviderError> {
        guard let url = Self.searchURL(apiKey: apiKey, query: query, page: page, locale: locale) else { return .failure(.disallowedURL) }
        return await data(from: url).flatMap { GifResponse.page(from: $0, page: page, provider: info) }
    }
}
