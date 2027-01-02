//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

struct ServiceCardsSessionTests {
    private struct AllApproved: ServiceCardApprovalsProtocol {
        let isEmpty = false
        
        func isApproved(_ source: ServiceCardSource) -> Bool {
            true
        }
    }
    
    private static let source = ServiceCardSource(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org")
    
    private let userID = "@alice:example.org"
    private let otherUserID = "@bob:example.org"
    private let keychainController = KeychainControllerMock(.init())
    private let serviceCardsStore: InMemoryServiceCardsStore
    private let store: UserSessionStore
    
    init() {
        let connections = ["https://craft.example.org": ServiceConnection(token: ServiceSecret("token"), expiresAt: .distantFuture, sources: [Self.source])]
        serviceCardsStore = InMemoryServiceCardsStore([userID: connections, otherUserID: connections])
        store = UserSessionStore(keychainController: keychainController,
                                 clientFactory: ClientFactoryMock(.init()),
                                 appSettings: .volatile(),
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 appHooks: AppHooks(),
                                 networkMonitor: NetworkMonitorMock(.init()),
                                 serviceCardsStore: serviceCardsStore)
    }
    
    @Test
    func logoutRemovesOnlyTheConnectionsOfTheAccount() {
        keychainController.restorationTokensReturnValue = []
        let api = ServiceCardsAPIMock()
        let serviceCards = ServiceCards(userID: userID,
                                        approvals: AllApproved(),
                                        api: api,
                                        store: serviceCardsStore,
                                        joinedRoomIDsPublisher: Empty().eraseToAnyPublisher(),
                                        hasLeftRoom: { _ in false },
                                        foregroundPublisher: Empty().eraseToAnyPublisher())
        let userSession = UserSessionMock(.init(clientProxy: ClientProxyMock(.init(userID: userID)), serviceCards: serviceCards))
        #expect(serviceCardsStore.connections.keys.sorted() == [userID, otherUserID])
        
        store.logout(userSession: userSession)
        
        #expect(serviceCardsStore.connections.keys.sorted() == [otherUserID])
    }
    
    @Test
    func resetRemovesAllConnections() {
        store.reset()
        #expect(serviceCardsStore.connections.isEmpty)
    }
    
    @Test
    func failedRestorationRemovesTheConnectionsOfTheAccount() async {
        let session = Session(accessToken: "accessToken", refreshToken: nil, userId: userID, deviceId: "deviceID",
                              homeserverUrl: "https://example.org", oauthData: nil, slidingSyncVersion: .native)
        let token = RestorationToken(session: session, sessionDirectories: .init(), passphrase: RestorationTokenFixtures.passphrase, pusherNotificationClientIdentifier: nil)
        keychainController.restorationTokensReturnValue = [KeychainCredentials(userID: userID, restorationToken: token)]
        
        _ = await store.restoreUserSession(userID: userID)
        
        #expect(serviceCardsStore.connections.keys.sorted() == [otherUserID])
    }
}
