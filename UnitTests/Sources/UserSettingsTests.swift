//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct UserSettingsTests {
    private let store = VolatileUserDefaults()
    private let appSettings: AppSettings
    private let aliceSettings: UserSettings
    private let bobSettings: UserSettings
    
    init() {
        appSettings = AppSettings(store: store)
        aliceSettings = appSettings.userSettings(for: "@alice:example.com")
        bobSettings = appSettings.userSettings(for: "@bob:example.com")
    }
    
    @Test
    func accountSettingsAreScopedToAccount() {
        // Given settings for two different accounts.
        #expect(aliceSettings.account.searchBreadcrumbs.isEmpty)
        #expect(bobSettings.account.searchBreadcrumbs.isEmpty)
        
        // When updating an account setting for Alice.
        aliceSettings.account.searchBreadcrumbs = [.query("Alice")]
        
        // Then only Alice should see the change.
        #expect(aliceSettings.account.searchBreadcrumbs == [.query("Alice")])
        #expect(bobSettings.account.searchBreadcrumbs.isEmpty)
    }
    
    @Test
    func appSettingsAreShared() {
        // Given settings for two different accounts.
        #expect(!appSettings.hasSignedInBefore)
        #expect(!aliceSettings.app.hasSignedInBefore)
        #expect(!bobSettings.app.hasSignedInBefore)
        
        // When updating an app setting through Alice's settings.
        aliceSettings.app.hasSignedInBefore = true
        
        // Then the change should be seen by the app and every account.
        #expect(appSettings.hasSignedInBefore)
        #expect(aliceSettings.app.hasSignedInBefore)
        #expect(bobSettings.app.hasSignedInBefore)
    }
    
    @Test
    func migrateAppSettingsValueToAccountSettings() throws {
        // Given a store containing values saved under the keys previously used by the app settings.
        // These keys are hardcoded so that renaming a property breaks this test instead of the migration.
        store.set(true, forKey: "hasRunIdentityConfirmationOnboarding")
        try store.set(JSONEncoder().encode([SearchBreadcrumb.query("Alice")]), forKey: "searchBreadcrumbs")
        #expect(store.object(forKey: "hasRunIdentityConfirmationOnboarding") != nil)
        #expect(store.object(forKey: "searchBreadcrumbs") != nil)
        #expect(!aliceSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(aliceSettings.account.searchBreadcrumbs.isEmpty)
        
        // When migrating those values into Alice's account settings.
        aliceSettings.account.migrateAppSettingsValue(\.hasRunIdentityConfirmationOnboardingKey)
        aliceSettings.account.migrateAppSettingsValue(\.searchBreadcrumbsKey)
        
        // Then the values should belong to Alice only.
        #expect(aliceSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(aliceSettings.account.searchBreadcrumbs == [.query("Alice")])
        #expect(!bobSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(bobSettings.account.searchBreadcrumbs.isEmpty)
        #expect(store.object(forKey: "hasRunIdentityConfirmationOnboarding") == nil)
        #expect(store.object(forKey: "searchBreadcrumbs") == nil)
    }
    
    @Test
    func resetSessionSpecificSettings() {
        // Given app settings and account settings for two different accounts.
        appSettings.hasSignedInBefore = true
        aliceSettings.account.hasRunIdentityConfirmationOnboarding = true
        aliceSettings.account.searchBreadcrumbs = [.query("Alice")]
        bobSettings.account.hasRunIdentityConfirmationOnboarding = true
        bobSettings.account.searchBreadcrumbs = [.query("Bob")]
        #expect(appSettings.hasSignedInBefore)
        #expect(aliceSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(aliceSettings.account.searchBreadcrumbs == [.query("Alice")])
        #expect(bobSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(bobSettings.account.searchBreadcrumbs == [.query("Bob")])
        
        // When resetting Alice's session specific settings.
        aliceSettings.account.reset()
        
        // Then only Alice's account settings should be reset.
        #expect(!aliceSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(aliceSettings.account.searchBreadcrumbs.isEmpty)
        #expect(bobSettings.account.hasRunIdentityConfirmationOnboarding)
        #expect(bobSettings.account.searchBreadcrumbs == [.query("Bob")])
        #expect(appSettings.hasSignedInBefore)
    }
    
    // MARK: - Migrations
    
    @Test
    func anAccountWithoutAStoredVersionHasNothingToMigrate() {
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func anAccountOnTheLaunchedVersionHasNothingToMigrate() {
        aliceSettings.account.lastVersionMigrated = "26.10.8"
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func anAccountOnAnOlderVersionIsMigratedFromIt() {
        aliceSettings.account.recordUpdate(from: "25.9.12")
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8")?.description == "25.9.12")
        #expect(bobSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func anInterruptedLaunchLeavesTheMigrationsToTheNextOne() {
        // Given an update whose first launch ended before the session was migrated.
        aliceSettings.account.recordUpdate(from: "25.9.12")
        appSettings.lastVersionLaunched = "26.10.8"
        
        // When launching the same version again.
        let relaunchedSettings = AppSettings(store: store)
        let account = relaunchedSettings.userSettings(for: "@alice:example.com").account
        
        // Then the session should still be migrated from the version before the update.
        #expect(account.versionToMigrate(to: relaunchedSettings.lastVersionLaunched)?.description == "25.9.12")
        
        // Even when another update comes first.
        account.recordUpdate(from: "26.10.8")
        #expect(account.versionToMigrate(to: "26.11.0")?.description == "25.9.12")
    }
    
    @Test
    func aMigratedAccountIsOnlyMigratedAgainAfterTheNextUpdate() {
        // Given an account that finished migrating.
        aliceSettings.account.recordUpdate(from: "25.9.12")
        aliceSettings.account.lastVersionMigrated = "26.10.8"
        
        // Then a second launch has nothing to migrate.
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
        
        // And the next update only migrates from the version that was finished.
        aliceSettings.account.recordUpdate(from: "26.10.8")
        #expect(aliceSettings.account.versionToMigrate(to: "26.11.0")?.description == "26.10.8")
    }
    
    @Test
    func aNewSignInHasNothingToMigrate() {
        // Given an account signing in on a version that this device was updated to.
        appSettings.lastVersionLaunched = "26.10.7"
        appSettings.recordNewLogin(for: aliceSettings.account, version: "26.10.8")
        
        #expect(appSettings.lastVersionLaunched == "26.10.7")
        #expect(aliceSettings.account.versionToMigrate(to: appSettings.lastVersionLaunched) == nil)
    }
    
    // MARK: - Launch
    
    @Test
    func onlyALaunchWithoutAStoredVersionWipes() {
        #expect(launchMigration(hasAccounts: false, lastVersionLaunched: nil) == .wipe)
        // The keychain outlives a deleted app.
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil) == .wipe)
        
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12").previousVersion == "25.9.12")
        #expect(launchMigration(hasAccounts: false, lastVersionLaunched: "25.09.12").previousVersion == "25.9.12")
    }
    
    @Test
    func dataMovedIntoTheAppGroupIsNotWiped() {
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil, appGroupMigration: .migrated) == .recordVersion)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil, appGroupMigration: .deferred) == .leaveToNextLaunch)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12", appGroupMigration: .deferred) == .leaveToNextLaunch)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12", appGroupMigration: .migrated).previousVersion == "25.9.12")
    }
    
    @Test
    func aLaunchBeforeTheFirstUnlockNeverWipes() {
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: nil) == .awaitFirstUnlock)
        // The unlock came between reading the settings and the keychain.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: true, lastVersionLaunched: nil) == .awaitFirstUnlock)
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: "26.10.8") == .awaitFirstUnlock)
        
        // The check also fails on a full disk, which must not hold back an account that could be read.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: true, lastVersionLaunched: "26.10.8").previousVersion == "26.10.8")
    }
    
    @Test
    func aLoginAfterALaunchThatStoredNoVersionIsNotWiped() {
        // Given a fresh install whose first launch couldn't store its version, e.g. on a full disk.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: appSettings.lastVersionLaunched) == .awaitFirstUnlock)
        #expect(appSettings.lastVersionLaunched == nil)
        
        // When signing in without closing the app.
        appSettings.recordNewLogin(for: aliceSettings.account, version: "26.10.8")
        
        // Then the next launch keeps the account and has nothing to migrate.
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: appSettings.lastVersionLaunched).previousVersion == "26.10.8")
        #expect(aliceSettings.account.versionToMigrate(to: appSettings.lastVersionLaunched) == nil)
    }
    
    // MARK: - Helpers
    
    private func launchMigration(isBeforeFirstUnlock: Bool = false,
                                 hasAccounts: Bool,
                                 lastVersionLaunched: String?,
                                 appGroupMigration: AppGroupMigration.Outcome = .nothingToMigrate) -> LaunchMigration {
        LaunchMigration(isBeforeFirstUnlock: isBeforeFirstUnlock,
                        hasAccounts: hasAccounts,
                        lastVersionLaunched: lastVersionLaunched,
                        appGroupMigration: appGroupMigration)
    }
}

private extension LaunchMigration {
    var previousVersion: String? {
        guard case .migrate(let previousVersion) = self else { return nil }
        return previousVersion.description
    }
}
