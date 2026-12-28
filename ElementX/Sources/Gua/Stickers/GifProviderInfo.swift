//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// What a provider says about itself, so nothing else in the app has to name one.
nonisolated struct GifProviderInfo: Hashable, Sendable {
    nonisolated struct Attribution: Hashable, Sendable {
        let text: String
        let url: URL?
    }
    
    /// Stored with favourites and recents, so it never changes.
    let id: String
    let name: String
    /// `nil` leaves it to the app's own words.
    let searchPlaceholder: String?
    let attribution: Attribution?
    let allowedHosts: [GifHost]
    
    func allows(_ url: URL) -> Bool {
        GifHost.isSchemeAllowed(of: url) && allowedHosts.contains { $0.matches(url) }
    }
}

/// Where a provider's requests may go.
nonisolated enum GifHost: Hashable, Sendable {
    case exact(name: String, port: Int?)
    /// One label starting with `prefix`: `static` below `klipy.com` is `static2.klipy.com` but never `static.other.klipy.com`.
    case labelPrefix(_ prefix: String, domain: String)
    
    #if DEBUG
    static let allowsLocalHTTP = true
    #else
    static let allowsLocalHTTP = false
    #endif
    
    /// The names of the computer a simulator or an emulator runs on.
    private static let localNames: Set = ["localhost", "127.0.0.1", "::1", "10.0.2.2"]
    private static let defaultPorts = ["https": 443, "http": 80]
    
    /// Takes a full host name or `host:port`, and nothing with a scheme, a path or a wildcard.
    init?(_ value: String) {
        guard value.allSatisfy(\.isASCII),
              let match = value.lowercased().wholeMatch(of: /(\[::1\]|(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)*[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)(?::([0-9]{1,5}))?/) else {
            return nil
        }
        let port = match.2.flatMap { Int($0) }
        guard port.map((1...65535).contains) ?? true else { return nil }
        self = .exact(name: Self.withoutBrackets(String(match.1)), port: port)
    }
    
    func matches(_ url: URL) -> Bool {
        guard let host = Self.name(of: url), let defaultPort = Self.defaultPort(of: url) else { return false }
        let port = url.port ?? defaultPort
        switch self {
        case .exact(let name, let allowedPort):
            return host == name && port == allowedPort ?? defaultPort
        case .labelPrefix(let prefix, let domain):
            guard port == defaultPort, host.hasPrefix(prefix), host.hasSuffix(".\(domain)") else { return false }
            let label = host.dropFirst(prefix.count).dropLast(domain.count + 1)
            return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
    
    /// Only `https`, and in debug builds `http` to a service on the developer's computer.
    static func isSchemeAllowed(of url: URL, allowsLocalHTTP: Bool = GifHost.allowsLocalHTTP) -> Bool {
        switch url.scheme?.lowercased() {
        case "https": true
        case "http": allowsLocalHTTP && name(of: url).map(localNames.contains) == true
        default: false
        }
    }
    
    private static func name(of url: URL) -> String? {
        url.host().map { withoutBrackets($0.lowercased()) }
    }
    
    private static func defaultPort(of url: URL) -> Int? {
        url.scheme.flatMap { defaultPorts[$0.lowercased()] }
    }
    
    private static func withoutBrackets(_ name: String) -> String {
        name.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }
}
