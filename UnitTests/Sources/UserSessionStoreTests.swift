//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

@MainActor
struct UserSessionStoreTests {
    let keychainController = KeychainControllerMock(.init())
    let clientFactory = ClientFactoryMock(.init())
    let store: UserSessionStore
    
    init() {
        store = UserSessionStore(keychainController: keychainController,
                                 clientFactory: clientFactory,
                                 appSettings: .volatile(),
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 appHooks: AppHooks(),
                                 networkMonitor: NetworkMonitorMock(.init()),
                                 openRetryDelay: .zero)
    }
    
    // MARK: - Accessors
    
    @Test
    func hasSessions() {
        #expect(!store.hasSessions)
        
        keychainController.restorationTokensReturnValue = [makeCredentials(sessionDirectories: .init())]
        #expect(store.hasSessions)
    }
    
    @Test
    func userIDs() {
        keychainController.restorationTokensReturnValue = [makeCredentials(sessionDirectories: .init(), userID: "@alice:matrix.org"),
                                                           makeCredentials(sessionDirectories: .init(), userID: "@bob:matrix.org")]
        #expect(store.userIDs == ["@alice:matrix.org", "@bob:matrix.org"])
    }
    
    // MARK: - Restoration
    
    @Test
    func restoreUnknownAccount() async {
        guard case .failure(.unknownAccount) = await store.restoreUserSession(userID: "@alice:matrix.org") else {
            Issue.record("Restoration should fail when there are no credentials.")
            return
        }
    }
    
    @Test
    func restoreWithMissingUserData() async {
        // Given credentials whose session data is no longer on disk.
        let credentials = makeCredentials(sessionDirectories: .init())
        keychainController.restorationTokensReturnValue = [credentials]
        
        // When restoring the session.
        guard case .failure(.failedRestoringLogin) = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should fail when the non-transient user data is missing.")
            return
        }
        
        // Then the credentials should have been discarded.
        #expect(keychainController.removeRestorationTokenForUsernameReceivedInvocations == [credentials.userID])
    }
    
    @Test
    func restoreKeepsTheAccountWhenTheKeychainCannotBeRead() async throws {
        // Given valid session data but a keychain that reads as empty, e.g. before the first unlock after a restart.
        let sessionDirectories = try makeValidSessionDirectories()
        defer { try? sessionDirectories.delete() }
        let credentials = makeCredentials(sessionDirectories: sessionDirectories)
        keychainController.restorationTokensReturnValue = []
        
        // When restoring the session.
        guard case .failure(.unknownAccount) = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should fail without the credentials.")
            return
        }
        
        // Then nothing should have been deleted.
        #expect(!keychainController.removeRestorationTokenForUsernameCalled)
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockCryptoStorePath))
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockStateStorePath))
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockEventCachePath))
        
        // And the session should open once the keychain can be read.
        keychainController.restorationTokensReturnValue = [credentials]
        guard case .success = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should succeed.")
            return
        }
    }
    
    @Test
    func restoreKeepsTheAccountWhenClientCreationFails() async throws {
        // Given valid session data but a client factory that always fails.
        let sessionDirectories = try makeValidSessionDirectories()
        defer { try? sessionDirectories.delete() }
        let credentials = makeCredentials(sessionDirectories: sessionDirectories)
        keychainController.restorationTokensReturnValue = [credentials]
        clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksClosure = { _, _, _, _ in throw TestError.generic }
        
        // When restoring the session.
        guard case .failure(.failedOpeningSession) = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should fail when the client can't be created.")
            return
        }
        
        // Then the credentials and the data should be kept, except for the event cache which the last attempt goes without.
        #expect(clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksCallsCount == 3)
        #expect(!keychainController.removeRestorationTokenForUsernameCalled)
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockCryptoStorePath))
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockStateStorePath))
        #expect(!FileManager.default.fileExists(atPath: sessionDirectories.mockEventCachePath))
    }
    
    @Test
    func restoreSucceedsOnTheSecondAttempt() async throws {
        // Given a client factory that only fails the first time, e.g. while the NSE upgrades the same databases.
        let sessionDirectories = try makeValidSessionDirectories()
        defer { try? sessionDirectories.delete() }
        let credentials = makeCredentials(sessionDirectories: sessionDirectories)
        keychainController.restorationTokensReturnValue = [credentials]
        clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksClosure = { [clientFactory] credentials, _, _, _ in
            guard clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksCallsCount > 1 else { throw TestError.generic }
            return ClientSDKMock(.init(userID: credentials.userID))
        }
        
        // When restoring the session.
        guard case .success = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should succeed.")
            return
        }
        
        // Then nothing should have been deleted.
        #expect(clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksCallsCount == 2)
        #expect(!keychainController.removeRestorationTokenForUsernameCalled)
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockEventCachePath))
    }
    
    @Test
    func restoreSucceedsWithoutAnUnusableEventCache() async throws {
        // Given a client factory that fails for as long as the event cache exists.
        let sessionDirectories = try makeValidSessionDirectories()
        defer { try? sessionDirectories.delete() }
        let credentials = makeCredentials(sessionDirectories: sessionDirectories)
        keychainController.restorationTokensReturnValue = [credentials]
        clientFactory.makeAppClientCredentialsClientSessionDelegateAppSettingsAppHooksClosure = { credentials, _, _, _ in
            guard !FileManager.default.fileExists(atPath: sessionDirectories.mockEventCachePath) else { throw TestError.generic }
            return ClientSDKMock(.init(userID: credentials.userID))
        }
        
        // When restoring the session.
        guard case .success = await store.restoreUserSession(userID: credentials.userID) else {
            Issue.record("Restoration should succeed.")
            return
        }
        
        // Then only the event cache should have been deleted.
        #expect(!keychainController.removeRestorationTokenForUsernameCalled)
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockCryptoStorePath))
        #expect(FileManager.default.fileExists(atPath: sessionDirectories.mockStateStorePath))
    }
    
    @Test
    func restoreSucceeds() async throws {
        // Given valid session data for Alice, stored after another account.
        let sessionDirectories = try makeValidSessionDirectories()
        defer { try? sessionDirectories.delete() }
        keychainController.restorationTokensReturnValue = [makeCredentials(sessionDirectories: .init(), userID: "@bob:matrix.org"),
                                                           makeCredentials(sessionDirectories: sessionDirectories)]
        
        // When restoring Alice's session.
        guard case .success(let userSession) = await store.restoreUserSession(userID: "@alice:matrix.org") else {
            Issue.record("Restoration should succeed.")
            return
        }
        
        // Then a user session should be built for Alice's client.
        #expect(userSession.clientProxy.userID == "@alice:matrix.org")
    }
    
    // MARK: - Session creation
    
    @Test
    func userSessionForClientSucceeds() async {
        // Given a freshly authenticated client from the SDK.
        let client = ClientSDKMock(.init(userID: "@alice:matrix.org"))
        let sessionDirectories = SessionDirectories()
        
        // When creating a user session for it.
        guard case .success(let userSession) = await store.userSession(for: client, sessionDirectories: sessionDirectories, passphrase: RestorationTokenFixtures.passphrase) else {
            Issue.record("Creating the session should succeed.")
            return
        }
        
        // Then the session should be built and its restoration token persisted.
        #expect(userSession.clientProxy.userID == "@alice:matrix.org")
        #expect(keychainController.setRestorationTokenForUsernameReceivedArguments?.forUsername == "@alice:matrix.org")
        #expect(keychainController.setRestorationTokenForUsernameReceivedArguments?.restorationToken.passphrase == RestorationTokenFixtures.passphrase)
    }
    
    @Test
    func userSessionForClientFails() async {
        // Given a freshly authenticated client that fails to provide its session.
        let client = ClientSDKMock(.init(userID: "@alice:matrix.org"))
        client.sessionThrowableError = TestError.generic
        
        // When creating a user session for it.
        guard case .failure(.failedSettingUpSession) = await store.userSession(for: client, sessionDirectories: .init(), passphrase: RestorationTokenFixtures.passphrase) else {
            Issue.record("Creating the session should fail.")
            return
        }
        
        // Then nothing should have been persisted.
        #expect(!keychainController.setRestorationTokenForUsernameCalled)
    }
    
    // MARK: - Logout/Reset
    
    @Test
    func logout() {
        // Given a stored session.
        let userID = "@alice:matrix.org"
        keychainController.restorationTokensReturnValue = [makeCredentials(sessionDirectories: .init(), userID: userID)]
        let userSession = UserSessionMock(.init(clientProxy: ClientProxyMock(.init(userID: userID))))
        
        // When logging out.
        store.logout(userSession: userSession)
        
        // Then the stored credentials should be removed.
        #expect(keychainController.removeRestorationTokenForUsernameReceivedInvocations == [userID])
    }
    
    @Test
    func reset() {
        store.reset()
        #expect(keychainController.removeAllRestorationTokensCalled)
    }
    
    @Test
    func resetKeepsTheRecoveryKeys() {
        // Given two accounts whose recovery keys are stored with the tokens until they're read.
        keychainController.restorationTokensReturnValue = [makeCredentials(sessionDirectories: .init(), userID: "@alice:matrix.org"),
                                                           makeCredentials(sessionDirectories: .init(), userID: "@bob:matrix.org")]
        var readUserIDsWhenRemovingTokens: [String]?
        keychainController.removeAllRestorationTokensClosure = { [keychainController] in
            readUserIDsWhenRemovingTokens = keychainController.recoveryKeyForUsernameReceivedInvocations
        }
        
        // When resetting the store.
        store.reset()
        
        // Then the keys should be read before the tokens are removed, and never deleted.
        #expect(readUserIDsWhenRemovingTokens == ["@alice:matrix.org", "@bob:matrix.org"])
        #expect(!keychainController.removeRecoveryKeyForUsernameCalled)
    }
    
    // MARK: - Helpers
    
    private enum TestError: Error { case generic }
    
    private func makeCredentials(sessionDirectories: SessionDirectories, userID: String = "@alice:matrix.org") -> KeychainCredentials {
        let session = Session(accessToken: "accessToken",
                              refreshToken: nil,
                              userId: userID,
                              deviceId: "deviceID",
                              homeserverUrl: "https://matrix.org",
                              oauthData: nil,
                              slidingSyncVersion: .native)
        let restorationToken = RestorationToken(session: session,
                                                sessionDirectories: sessionDirectories,
                                                passphrase: RestorationTokenFixtures.passphrase,
                                                pusherNotificationClientIdentifier: nil)
        return KeychainCredentials(userID: userID, restorationToken: restorationToken)
    }
    
    private func makeValidSessionDirectories() throws -> SessionDirectories {
        // Outside of the shared container, which other tests delete by resetting a store.
        let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
        let sessionDirectories = SessionDirectories(dataDirectory: directory.appending(component: "Data"),
                                                    cacheDirectory: directory.appending(component: "Caches"))
        try FileManager.default.createDirectory(at: sessionDirectories.dataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessionDirectories.cacheDirectory, withIntermediateDirectories: true)
        sessionDirectories.generateMockData()
        return sessionDirectories
    }
}
