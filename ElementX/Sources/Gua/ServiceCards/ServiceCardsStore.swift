//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import KeychainAccess

/// This device's connection to one service, and everything kept because of it.
nonisolated struct ServiceConnection: Hashable, Codable, Sendable {
    struct SavedSnapshot: Hashable, Codable, Sendable {
        let snapshot: ServiceCardSnapshot
        let receivedAt: Date
    }
    
    let token: ServiceSecret
    let expiresAt: Date
    /// Where the cards of this service were seen. Without any of them left, the connection ends.
    var sources: Set<ServiceCardSource>
    /// By card ref.
    var snapshots: [String: SavedSnapshot] = [:]
    var lastUsedAppID: String?
    /// The target chosen for each payment app that has two, by app.
    var chosenTargetIDs: [String: String] = [:]
}

nonisolated extension ServiceConnection {
    /// What an update must never lose, read when the rest of a saved connection no longer can be.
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

/// Protected storage for the connections of each account, by the origin of the service.
protocol ServiceCardsStoreProtocol {
    func connections(forUserID userID: String) throws -> [String: ServiceConnection]
    func setConnections(_ connections: [String: ServiceConnection], forUserID userID: String) throws
    func removeConnections(forUserID userID: String) throws
    func removeAll() throws
}

/// The keychain, on this device only and never synchronised. It holds a token and amounts, so it needs the device unlocked.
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
            // Written by another version. The saved values are only a copy, so they go and the connections stay.
            if let kept = try? JSONDecoder().decode([String: ServiceConnection.Kept].self, from: data) {
                MXLog.error("The saved service card values are unreadable, keeping only the connections.")
                let connections = kept.mapValues(ServiceConnection.init)
                // The token is in hand, so a failed write only means the values are read the same way next time.
                do {
                    try setConnections(connections, forUserID: userID)
                } catch {
                    MXLog.error("Failed saving the readable service connections again: \(error)")
                }
                return connections
            }
            // Connecting again is the only way to repair it.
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
