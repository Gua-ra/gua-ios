//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import KeychainAccess

nonisolated struct ServiceConnection: Hashable, Codable, Sendable {
    struct SavedSnapshot: Hashable, Codable, Sendable {
        let snapshot: ServiceCardSnapshot
        let receivedAt: Date
    }
    
    let token: ServiceSecret
    let expiresAt: Date
    /// The connection is deleted when the set becomes empty.
    var sources: Set<ServiceCardSource>
    var snapshots: [String: SavedSnapshot] = [:]
    var lastUsedAppID: String?
    var chosenTargetIDs: [String: String] = [:]
}

nonisolated extension ServiceConnection {
    /// Fields that must remain decodable across app versions. Used as a fallback when the full connection cannot be decoded.
    struct Kept: Decodable {
        let token: ServiceSecret
        let expiresAt: Date
        let sources: Set<ServiceCardSource>
        let lastUsedAppID: String?
        let chosenTargetIDs: [String: String]?
    }
    
    init(_ kept: Kept) {
        self.init(token: kept.token,
                  expiresAt: kept.expiresAt,
                  sources: kept.sources,
                  lastUsedAppID: kept.lastUsedAppID,
                  chosenTargetIDs: kept.chosenTargetIDs ?? [:])
    }
}

protocol ServiceCardsStoreProtocol {
    func connections(forUserID userID: String) throws -> [String: ServiceConnection]
    func setConnections(_ connections: [String: ServiceConnection], forUserID userID: String) throws
    func removeConnections(forUserID userID: String) throws
    func removeAll() throws
}

/// The Keychain items contain tokens and amounts. They must stay on this device, excluded from iCloud Keychain and readable only while
/// the device is unlocked.
final class ServiceCardsStore: ServiceCardsStoreProtocol {
    private let keychain: Keychain
    
    init(service: String = InfoPlistReader.main.baseBundleIdentifier + ".keychain.service-cards",
         accessGroup: String = InfoPlistReader.main.keychainAccessGroupIdentifier) {
        keychain = Keychain(service: service, accessGroup: accessGroup)
            .synchronizable(false)
            .accessibility(.whenUnlockedThisDeviceOnly)
    }
    
    func connections(forUserID userID: String) throws -> [String: ServiceConnection] {
        guard let data = try keychain.getData(userID) else {
            return [:]
        }
        do {
            return try JSONDecoder().decode([String: ServiceConnection].self, from: data)
        } catch {
            // Another app version may have written the data.
            if let kept = try? JSONDecoder().decode([String: ServiceConnection.Kept].self, from: data) {
                MXLog.error("The saved service card values are unreadable, keeping only the connections.")
                let connections = kept.mapValues(ServiceConnection.init)
                // A failed write must not fail the read. The next read repeats the recovery.
                do {
                    try setConnections(connections, forUserID: userID)
                } catch {
                    MXLog.error("Failed saving the readable service connections again: \(error)")
                }
                return connections
            }
            // Unrecoverable. The user must connect again.
            MXLog.error("The saved service connections are unreadable, removing them.")
            try keychain.remove(userID)
            return [:]
        }
    }
    
    func setConnections(_ connections: [String: ServiceConnection], forUserID userID: String) throws {
        guard !connections.isEmpty else {
            return try removeConnections(forUserID: userID)
        }
        try keychain.set(JSONEncoder().encode(connections), key: userID)
    }
    
    func removeConnections(forUserID userID: String) throws {
        try keychain.remove(userID)
    }
    
    func removeAll() throws {
        try keychain.removeAll()
    }
}
