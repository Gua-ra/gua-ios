//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
@testable import ElementX
import Foundation
import Testing

struct ServiceConnectAttemptTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let attempt: ServiceConnectAttempt
    
    init() {
        attempt = ServiceConnectAttempt(service: "https://craft.example.org", startedAt: start)
    }
    
    @Test
    func authorizationURLContainsThePKCEParameters() throws {
        let url = try #require(attempt.url)
        #expect(url.absoluteString.hasPrefix("https://craft.example.org/conectar?"))
        #expect(try query("redirect_uri", of: url) == "https://gua.global/connect/return")
        #expect(try query("code_challenge_method", of: url) == "S256")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.count == 4)
        
        let challenge = Data(SHA256.hash(data: Data(attempt.verifier.value.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(try query("code_challenge", of: url) == challenge)
        #expect(!url.absoluteString.contains(attempt.verifier.value))
    }
    
    @Test
    func secretsAreUniquePerAttempt() throws {
        let other = ServiceConnectAttempt(service: attempt.service, startedAt: start)
        // 32 bytes in base64url without padding.
        #expect(attempt.verifier.value.count == 43)
        #expect(try state().count == 43)
        #expect(attempt.verifier != other.verifier)
        #expect(try state() != query("state", of: #require(other.url)))
        #expect(try state() != attempt.verifier.value)
    }
    
    @Test
    func validCallbackReturnsTheCode() throws {
        #expect(try result("?code=abc&state=\(state())") == .success(ServiceSecret("abc")))
    }
    
    @Test
    func rejectsInvalidState() throws {
        let state = try state()
        for query in ["?code=abc&state=other", "?code=abc", "?code=abc&state=", "?code=abc&state=\(state)a", "?code=abc&state=\(state.dropLast())",
                      "?code=abc&state=\(state)&state=\(state)", "?code=abc&state=\(state)&state=other", "?code=abc&state=\(state.uppercased())"] {
            #expect(try result(query) == .failure(.invalidReturn), "\(query)")
        }
    }
    
    @Test
    func errorsRequireAValidState() throws {
        #expect(try result("?error=access_denied&state=other") == .failure(.invalidReturn))
        #expect(try result("?error=access_denied&state=\(state())") == .failure(.cancelled))
        #expect(try result("?error=server_error&state=\(state())") == .failure(.failed))
        #expect(try result("?error=server_error&code=abc&state=\(state())") == .failure(.failed))
    }
    
    @Test
    func rejectsInvalidCode() throws {
        for query in ["", "&code=", "&code=a%20b", "&code=a%0Ab", "&code=abc&code=abd", "&code=\(String(repeating: "a", count: 513))"] {
            #expect(try result("?state=\(state())\(query)") == .failure(.invalidReturn), "\(query)")
        }
    }
    
    @Test(arguments: ["http://gua.global/connect/return", "https://gua.global/connect/return/", "https://gua.global/connect", "https://gua.global.evil.example/connect/return",
                      "https://evil.example/connect/return", "https://sam@gua.global/connect/return", "https://gua.global:444/connect/return", "gua://connect/return"])
    func rejectsOtherCallbackURLs(address: String) throws {
        let url = try #require(URL(string: "\(address)?code=abc&state=\(state())"))
        #expect(attempt.code(from: url, at: start) == .failure(.invalidReturn))
    }
    
    @Test
    func attemptExpiresAfterTenMinutes() throws {
        let query = try "?code=abc&state=\(state())"
        #expect(try result(query, after: 600) == .success(ServiceSecret("abc")))
        #expect(try result(query, after: 601) == .failure(.invalidReturn))
        #expect(try result(query, after: -1) == .failure(.invalidReturn))
    }
    
    private func state() throws -> String {
        try query("state", of: #require(attempt.url))
    }
    
    private func query(_ name: String, of url: URL) throws -> String {
        try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value)
    }
    
    private func result(_ query: String, after seconds: TimeInterval = 1) throws -> Result<ServiceSecret, ServiceConnectError> {
        try attempt.code(from: #require(URL(string: "https://gua.global/connect/return\(query)")), at: start.addingTimeInterval(seconds))
    }
}
