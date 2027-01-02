//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// Persisted marker for an identity reset that the homeserver has not accepted yet. Must survive app termination.
/// While it is set, the local identity must not be exported to key storage.
enum IdentityResetPendingStore {
    private static func key(for userID: String) -> String {
        "gua.identityResetPending.\(userID)"
    }
    
    static func isPending(for userID: String) -> Bool {
        UserDefaults.standard.bool(forKey: key(for: userID))
    }
    
    static func markPending(for userID: String) {
        UserDefaults.standard.set(true, forKey: key(for: userID))
    }
    
    static func clear(for userID: String) {
        UserDefaults.standard.removeObject(forKey: key(for: userID))
    }
}
