//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

// sourcery: AutoMockable
nonisolated protocol GifServiceDiscoveryProtocol: Sendable {
    /// `nil` when the homeserver offers no GIF service that this app can use. Fails when the homeserver gave no answer.
    func provider(serverName: String) async -> Result<GifProvider?, GifProviderError>
}

/// Reads the well-known file of a homeserver.
final nonisolated class GifServiceDiscovery: GifServiceDiscoveryProtocol {
    private static let timeout: TimeInterval = 10
    
    private let language: String
    private let sessionConfiguration: URLSessionConfiguration
    private let client: GifHTTPClient
    
    init(language: String = Bundle.guaAppLanguage, sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        self.language = language
        self.sessionConfiguration = sessionConfiguration
        // The file may be served from another host, so any redirect is followed as long as it is secure.
        client = GifHTTPClient(sessionConfiguration: sessionConfiguration) { GifHost.isSchemeAllowed(of: $0) }
    }
    
    func provider(serverName: String) async -> Result<GifProvider?, GifProviderError> {
        guard let url = Self.wellKnownURL(serverName: serverName) else { return .success(nil) }
        
        switch await client.data(for: URLRequest(url: url, timeoutInterval: Self.timeout)) {
        case .success(let data):
            return .success(GifService(wellKnown: data, language: language).map {
                GuaGifProvider(service: $0, locale: language, sessionConfiguration: sessionConfiguration)
            })
        case .failure(.server(status: 404)):
            return .success(nil)
        case .failure(let error):
            return .failure(error)
        }
    }
    
    /// Plain `http` only for a test server on the developer's computer.
    private static func wellKnownURL(serverName: String) -> URL? {
        let path = "\(serverName)/.well-known/matrix/client"
        return URL(string: "http://\(path)").flatMap { GifHost.isSchemeAllowed(of: $0) ? $0 : nil } ?? URL(string: "https://\(path)")
    }
}
