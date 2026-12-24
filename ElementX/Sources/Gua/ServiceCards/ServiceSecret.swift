//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// A token, a sign-in code, a verifier or a payment code. Printing it, or anything that holds it, shows nothing.
nonisolated struct ServiceSecret: Hashable, Codable, Sendable {
    let value: String
    
    init(_ value: String) {
        self.value = value
    }
}

nonisolated extension ServiceSecret: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "[redacted]"
    }
    
    var debugDescription: String {
        description
    }
    
    var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

nonisolated extension ServiceCardObject {
    func token(_ key: String) throws -> ServiceSecret {
        let value = try required(string(key), key)
        guard ServiceSecret.isToken(value) else {
            throw ServiceCardFormatError(field: key)
        }
        return ServiceSecret(value)
    }
}

nonisolated extension ServiceSecret {
    /// Visible ASCII only, so it can travel in a header.
    static func isToken(_ value: String) -> Bool {
        (1...512).contains(value.utf8.count) && value.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }
}
