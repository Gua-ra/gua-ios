//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

@MainActor
final class StickerPushRulesTests {
    private let notificationSettings = NotificationSettingsProxyMock(with: .init())
    private var oneToOneMode: RoomNotificationModeProxy = .allMessages
    private var groupMode: RoomNotificationModeProxy = .allMessages
    private var pushRules: StickerPushRules!
    
    private let sound: [Action] = [.notify, .setTweak(value: .sound(value: "default"))]
    
    init() {
        notificationSettings.getDefaultRoomNotificationModeIsEncryptedIsOneToOneClosure = { [weak self] _, isOneToOne in
            (isOneToOne ? self?.oneToOneMode : self?.groupMode) ?? .mute
        }
        notificationSettings.getRawPushRulesReturnValue = #"{"global":{"underride":[]}}"#
        pushRules = StickerPushRules(notificationSettings: notificationSettings)
    }
    
    @Test
    func missingRulesAreAddedWithTheActionsOfMessages() async throws {
        pushRules.start()
        try await waitUntil { self.writtenRules.count == 2 }
        
        #expect(writtenRules.map(\.id) == ["global.gua.sticker_one_to_one", "global.gua.sticker_group"])
        #expect(writtenRules.map(\.kind) == [.underride, .underride])
        #expect(writtenRules.map(\.actions) == [sound, sound])
        #expect(writtenRules.map(\.conditions) == [[.eventMatch(key: "type", pattern: "m.sticker"), .roomMemberCount(prefix: .eq, count: 2)],
                                                   [.eventMatch(key: "type", pattern: "m.sticker"), .roomMemberCount(prefix: .gt, count: 2)]])
    }
    
    @Test
    func mentionsAndKeywordsOnlyIsSilent() async throws {
        groupMode = .mentionsAndKeywordsOnly
        
        pushRules.start()
        try await waitUntil { self.writtenRules.count == 2 }
        
        #expect(writtenRules.map(\.actions) == [sound, []])
    }
    
    @Test
    func rulesThatAreStoredAlreadyAreNotWritten() async throws {
        groupMode = .mentionsAndKeywordsOnly
        notificationSettings.getRawPushRulesReturnValue = storedRules(oneToOneNotifies: true, groupNotifies: false)
        
        pushRules.start()
        notificationSettings.callbacks.send(.settingsDidChange)
        try await waitUntil { self.notificationSettings.getRawPushRulesCallsCount == 2 }
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(writtenRules.isEmpty)
    }
    
    @Test
    func aStoredRuleThatDiffersIsReplaced() async throws {
        notificationSettings.getRawPushRulesReturnValue = storedRules(oneToOneNotifies: true, groupNotifies: false)
        
        pushRules.start()
        try await waitUntil { !self.writtenRules.isEmpty }
        
        #expect(writtenRules.map(\.id) == ["global.gua.sticker_group"])
        #expect(writtenRules.map(\.actions) == [sound])
    }
    
    @Test
    func theRuleFollowsTheDefaultWhenItIsChanged() async throws {
        notificationSettings.getRawPushRulesReturnValue = storedRules(oneToOneNotifies: true, groupNotifies: true)
        pushRules.start()
        try await waitUntil { self.notificationSettings.getRawPushRulesCallsCount == 1 }
        
        oneToOneMode = .mentionsAndKeywordsOnly
        notificationSettings.callbacks.send(.settingsDidChange)
        try await waitUntil { !self.writtenRules.isEmpty }
        
        #expect(writtenRules.map(\.id) == ["global.gua.sticker_one_to_one"])
        #expect(writtenRules.map(\.actions) == [[]])
    }
    
    @Test
    func aDefaultChangedBackBeforeTheNextSyncIsWrittenAgain() async throws {
        // What the last sync brought, whatever is written meanwhile.
        notificationSettings.getRawPushRulesReturnValue = storedRules(oneToOneNotifies: true, groupNotifies: true)
        pushRules.start()
        
        groupMode = .mentionsAndKeywordsOnly
        notificationSettings.callbacks.send(.settingsDidChange)
        try await waitUntil { self.writtenRules.count == 1 }
        groupMode = .allMessages
        notificationSettings.callbacks.send(.settingsDidChange)
        try await waitUntil { self.writtenRules.count == 2 }
        
        #expect(writtenRules.map(\.id) == ["global.gua.sticker_group", "global.gua.sticker_group"])
        #expect(writtenRules.map(\.actions) == [[], sound])
    }
    
    @Test
    func eachRuleIsWrittenOnceEvenIfTheServerNeverReturnsIt() async throws {
        pushRules.start()
        try await waitUntil { self.writtenRules.count == 2 }
        
        for _ in 0..<3 {
            notificationSettings.callbacks.send(.settingsDidChange)
        }
        try await waitUntil { self.notificationSettings.getRawPushRulesCallsCount == 4 }
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(writtenRules.count == 2)
    }
    
    @Test
    func afterSigningInTheRulesWaitForTheFirstSync() async throws {
        notificationSettings.getRawPushRulesReturnValue = nil
        pushRules.start()
        try await waitUntil { self.notificationSettings.getRawPushRulesCallsCount == 1 }
        #expect(writtenRules.isEmpty)
        
        notificationSettings.getRawPushRulesReturnValue = #"{"global":{}}"#
        notificationSettings.callbacks.send(.settingsDidChange)
        
        try await waitUntil { self.writtenRules.count == 2 }
    }
    
    @Test
    func aRuleThatFailsDoesNotHoldTheOtherBack() async throws {
        notificationSettings.setCustomPushRuleRuleIdRuleKindActionsConditionsClosure = { ruleID, _, _, _ in
            if ruleID == "global.gua.sticker_one_to_one" {
                throw NotificationSettingsError.UnableToAddPushRule
            }
        }
        
        pushRules.start()
        
        try await waitUntil { self.writtenRules.map(\.id) == ["global.gua.sticker_one_to_one", "global.gua.sticker_group"] }
    }
    
    @Test
    func aRuleThatFailedIsWrittenWhenTheSettingsChangeNext() async throws {
        var failures = 0
        notificationSettings.setCustomPushRuleRuleIdRuleKindActionsConditionsClosure = { _, _, _, _ in
            guard failures < 2 else { return }
            failures += 1
            throw NotificationSettingsError.UnableToAddPushRule
        }
        pushRules.start()
        try await waitUntil { failures == 2 }
        
        for _ in 0..<2 {
            notificationSettings.callbacks.send(.settingsDidChange)
        }
        try await waitUntil { self.notificationSettings.getRawPushRulesCallsCount == 3 }
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(writtenRules.map(\.id) == ["global.gua.sticker_one_to_one", "global.gua.sticker_group",
                                           "global.gua.sticker_one_to_one", "global.gua.sticker_group"])
    }
    
    @Test
    func nothingHappensUntilStickersAreTurnedOn() async throws {
        let appSettings = AppSettings.volatile()
        appSettings.guaStickersAndGifsEnabled = false
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let stickersAndGifs = StickersAndGifs(clientProxy: ClientProxyMock(.init(notificationSettings: notificationSettings)),
                                              appSettings: appSettings,
                                              sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"),
                                                                                     cacheDirectory: directory.appending(path: "cache")))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!notificationSettings.getRawPushRulesCalled)
        
        appSettings.guaStickersAndGifsEnabled = true
        
        try await waitUntil { self.writtenRules.count == 2 }
        withExtendedLifetime(stickersAndGifs) { }
    }
    
    // MARK: - Helpers
    
    private struct WrittenRule {
        let id: String
        let kind: RuleKind
        let actions: [Action]
        let conditions: [PushCondition]
    }
    
    private var writtenRules: [WrittenRule] {
        notificationSettings.setCustomPushRuleRuleIdRuleKindActionsConditionsReceivedInvocations.map {
            WrittenRule(id: $0.ruleId, kind: $0.ruleKind, actions: $0.actions, conditions: $0.conditions)
        }
    }
    
    /// The rules as a homeserver returns them, among one of its own.
    private func storedRules(oneToOneNotifies: Bool, groupNotifies: Bool) -> String {
        let sound = #"["notify",{"set_tweak":"sound","value":"default"}]"#
        return """
        {"global":{"override":[],"underride":[
          {"rule_id":"global.gua.sticker_one_to_one","default":false,"enabled":true,
           "conditions":[{"kind":"event_match","key":"type","pattern":"m.sticker"},{"kind":"room_member_count","is":"2"}],
           "actions":\(oneToOneNotifies ? sound : "[]")},
          {"rule_id":"global.gua.sticker_group","default":false,"enabled":true,
           "conditions":[{"kind":"event_match","key":"type","pattern":"m.sticker"},{"kind":"room_member_count","is":">2"}],
           "actions":\(groupNotifies ? sound : "[]")},
          {"rule_id":".m.rule.message","default":true,"enabled":true,
           "conditions":[{"kind":"event_match","key":"type","pattern":"m.room.message"}],
           "actions":\(sound)}
        ]}}
        """
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
