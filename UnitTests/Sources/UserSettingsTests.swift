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
    
    @Test
    func accountWithoutStoredVersionNeedsNoMigration() {
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func accountOnLaunchedVersionNeedsNoMigration() {
        aliceSettings.account.lastVersionMigrated = "26.10.8"
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func accountOnOlderVersionMigratesFromRecordedVersion() {
        aliceSettings.account.recordUpdate(from: "25.9.12")
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8")?.description == "25.9.12")
        #expect(bobSettings.account.versionToMigrate(to: "26.10.8") == nil)
    }
    
    @Test
    func pendingMigrationSurvivesInterruptedLaunch() {
        aliceSettings.account.recordUpdate(from: "25.9.12")
        appSettings.lastVersionLaunched = "26.10.8"
        
        let relaunchedSettings = AppSettings(store: store)
        let account = relaunchedSettings.userSettings(for: "@alice:example.com").account
        
        #expect(account.versionToMigrate(to: relaunchedSettings.lastVersionLaunched)?.description == "25.9.12")
        
        account.recordUpdate(from: "26.10.8")
        #expect(account.versionToMigrate(to: "26.11.0")?.description == "25.9.12")
    }
    
    @Test
    func migratedAccountIsNotMigratedAgainUntilNextUpdate() {
        aliceSettings.account.recordUpdate(from: "25.9.12")
        aliceSettings.account.lastVersionMigrated = "26.10.8"
        
        #expect(aliceSettings.account.versionToMigrate(to: "26.10.8") == nil)
        
        aliceSettings.account.recordUpdate(from: "26.10.8")
        #expect(aliceSettings.account.versionToMigrate(to: "26.11.0")?.description == "26.10.8")
    }
    
    @Test
    func newLoginNeedsNoMigration() {
        appSettings.lastVersionLaunched = "26.10.7"
        appSettings.recordNewLogin(for: aliceSettings.account, version: "26.10.8")
        
        #expect(appSettings.lastVersionLaunched == "26.10.7")
        #expect(aliceSettings.account.versionToMigrate(to: appSettings.lastVersionLaunched) == nil)
    }
    
    @Test
    func wipesDataOnlyWhenNoVersionIsStored() {
        #expect(launchMigration(hasAccounts: false, lastVersionLaunched: nil) == .wipe)
        // Keychain items persist after the app is deleted.
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil) == .wipe)
        
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12").previousVersion == "25.9.12")
        #expect(launchMigration(hasAccounts: false, lastVersionLaunched: "25.09.12").previousVersion == "25.9.12")
    }
    
    @Test
    func appGroupMigrationPreventsWipe() {
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil, appGroupMigration: .migrated) == .recordVersion)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: nil, appGroupMigration: .deferred) == .leaveToNextLaunch)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12", appGroupMigration: .deferred) == .leaveToNextLaunch)
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: "25.09.12", appGroupMigration: .migrated).previousVersion == "25.9.12")
    }
    
    @Test
    func doesNotWipeBeforeFirstUnlock() {
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: nil) == .awaitFirstUnlock)
        // The device was unlocked between reading the settings and reading the keychain.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: true, lastVersionLaunched: nil) == .awaitFirstUnlock)
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: "26.10.8") == .awaitFirstUnlock)
        
        // `isBeforeFirstUnlock` is also true when the disk is full. Accounts that can be read must still load.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: true, lastVersionLaunched: "26.10.8").previousVersion == "26.10.8")
    }
    
    @Test
    func newLoginIsNotWipedWhenPreviousLaunchStoredNoVersion() {
        // When the disk is full, the first launch cannot store its version.
        #expect(launchMigration(isBeforeFirstUnlock: true, hasAccounts: false, lastVersionLaunched: appSettings.lastVersionLaunched) == .awaitFirstUnlock)
        #expect(appSettings.lastVersionLaunched == nil)
        
        appSettings.recordNewLogin(for: aliceSettings.account, version: "26.10.8")
        
        #expect(launchMigration(hasAccounts: true, lastVersionLaunched: appSettings.lastVersionLaunched).previousVersion == "26.10.8")
        #expect(aliceSettings.account.versionToMigrate(to: appSettings.lastVersionLaunched) == nil)
    }
    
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
