//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

extension ServiceCards {
    /// - Parameter connections: Keyed by service origin. Connections without an approved source are removed.
    static func mock(approvals: ServiceCardApprovalsProtocol = ServiceCardApprovedList(nil),
                     connections: [String: ServiceConnection] = [:]) -> ServiceCards {
        let api = ServiceCardsAPIMock()
        api.connectServiceCodeVerifierReturnValue = .failure(.unavailable)
        api.cardRefServiceTokenReturnValue = .failure(.unavailable)
        api.paymentSheetServiceTokenReturnValue = .failure(.unavailable)
        api.paymentRefServiceTokenReturnValue = .failure(.unavailable)
        api.paymentCodeRefOptionMinorServiceTokenReturnValue = .failure(.unavailable)
        
        let userID = "@alice:example.org"
        return ServiceCards(userID: userID,
                            approvals: approvals,
                            api: api,
                            store: InMemoryServiceCardsStore([userID: connections]),
                            joinedRoomIDsPublisher: Empty().eraseToAnyPublisher(),
                            hasLeftRoom: { _ in false },
                            foregroundPublisher: Empty().eraseToAnyPublisher())
    }
}

final class InMemoryServiceCardsStore: ServiceCardsStoreProtocol {
    /// Keyed by user ID, then by service origin.
    private(set) var connections: [String: [String: ServiceConnection]]
    /// Thrown by every method when set, to simulate a locked device.
    var error: Error?
    
    init(_ connections: [String: [String: ServiceConnection]] = [:]) {
        self.connections = connections
    }
    
    func connections(forUserID userID: String) throws -> [String: ServiceConnection] {
        try throwIfNeeded()
        return connections[userID] ?? [:]
    }
    
    func setConnections(_ connections: [String: ServiceConnection], forUserID userID: String) throws {
        try throwIfNeeded()
        self.connections[userID] = connections.isEmpty ? nil : connections
    }
    
    func removeConnections(forUserID userID: String) throws {
        try throwIfNeeded()
        connections[userID] = nil
    }
    
    func removeAll() throws {
        try throwIfNeeded()
        connections = [:]
    }
    
    private func throwIfNeeded() throws {
        if let error {
            throw error
        }
    }
}
