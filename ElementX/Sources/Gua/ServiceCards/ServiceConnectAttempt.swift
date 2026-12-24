//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

enum ServiceConnectError: Error, Equatable {
    /// The person closed the page or refused the connection there.
    case cancelled
    /// Another attempt is still open.
    case busy
    /// The return address does not belong to this attempt, or came too late.
    case invalidReturn
    case failed
}

/// One sign-in at a service's own page, with PKCE. The verifier leaves the app only when the code is exchanged.
struct ServiceConnectAttempt {
    /// gua.global vouches for the app, so no other app can receive this address.
    static let returnHost = "gua.global"
    static let returnPath = "/connect/return"
    
    private static let lifetime: TimeInterval = 600
    
    let service: String
    let verifier: ServiceSecret
    private let state: ServiceSecret
    private let startedAt: Date
    
    var url: URL? {
        var components = URLComponents(string: service)
        components?.path = "/conectar"
        components?.queryItems = [URLQueryItem(name: "redirect_uri", value: "https://" + Self.returnHost + Self.returnPath),
                                  URLQueryItem(name: "state", value: state.value),
                                  URLQueryItem(name: "code_challenge", value: Self.encode(SHA256.hash(data: Data(verifier.value.utf8)))),
                                  URLQueryItem(name: "code_challenge_method", value: "S256")]
        return components?.url
    }
    
    init(service: String, startedAt: Date) {
        self.service = service
        self.startedAt = startedAt
        verifier = Self.randomSecret()
        state = Self.randomSecret()
    }
    
    /// The code in the address the page returned to, once that address proves to answer this attempt.
    func code(from returnURL: URL, at date: Date) -> Result<ServiceSecret, ServiceConnectError> {
        guard let components = URLComponents(url: returnURL, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host == Self.returnHost, components.path == Self.returnPath,
              components.user == nil, components.password == nil, components.port == nil,
              (0...Self.lifetime).contains(date.timeIntervalSince(startedAt)),
              let returnedState = Self.onlyValue("state", in: components),
              returnedState.utf8.elementsEqual(state.value.utf8) else {
            return .failure(.invalidReturn)
        }
        
        if components.queryItems?.contains(where: { $0.name == "error" }) == true {
            return .failure(Self.onlyValue("error", in: components) == "access_denied" ? .cancelled : .failed)
        }
        guard let code = Self.onlyValue("code", in: components), ServiceSecret.isToken(code) else {
            return .failure(.invalidReturn)
        }
        return .success(ServiceSecret(code))
    }
    
    /// Nil for a repeated parameter too, because readers disagree on which one counts.
    private static func onlyValue(_ name: String, in components: URLComponents) -> String? {
        let items = components.queryItems?.filter { $0.name == name } ?? []
        return items.count == 1 ? items[0].value : nil
    }
    
    /// 32 bytes from the system's secure generator.
    private static func randomSecret() -> ServiceSecret {
        ServiceSecret(SymmetricKey(size: .bits256).withUnsafeBytes { encode($0) })
    }
    
    private static func encode(_ bytes: some Sequence<UInt8>) -> String {
        GuaBase64URL.encode(Array(bytes))
    }
}
