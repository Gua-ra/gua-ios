//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation
import MatrixRustSDK

/// None of the server's push rules matches a sticker, so the account needs its own to be notified of one.
/// They follow the person's default for each kind of chat. Muted chats and the setting of a single chat still win,
/// because override and room rules are always checked before underride ones.
final class StickerPushRules {
    private let notificationSettings: NotificationSettingsProxyProtocol
    /// Whether each rule notifies as this session last wrote it. The stored rules show that only after the next sync, and a
    /// server that gives a rule back in another form would otherwise be written to over and over.
    private var writtenRules: [Rule: Bool] = [:]
    private var updateTask: Task<Void, Never>?
    private var cancellable: AnyCancellable?
    
    init(notificationSettings: NotificationSettingsProxyProtocol) {
        self.notificationSettings = notificationSettings
    }
    
    func start() {
        cancellable = notificationSettings.callbacks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.enqueueUpdate() }
        enqueueUpdate()
    }
    
    private func enqueueUpdate() {
        updateTask = Task { [weak self, updateTask] in
            await updateTask?.value
            await self?.update()
        }
    }
    
    private func update() async {
        do {
            // There are none before the first sync, which reports a change of the settings when it brings them.
            guard let rawPushRules = try await notificationSettings.getRawPushRules() else { return }
            
            for rule in Rule.allCases {
                let notifies = await isAllMessagesDefault(isOneToOne: rule == .oneToOne)
                let isUpToDate = writtenRules[rule].map { $0 == notifies } ?? rule.isStored(in: rawPushRules, notifies: notifies)
                
                // One that fails is tried again when the settings change next. A failed write changes none, so this can't loop.
                if !isUpToDate, await write(rule, notifies: notifies) {
                    writtenRules[rule] = notifies
                }
            }
        } catch {
            MXLog.error("Failed reading the push rules: \(error)")
        }
    }
    
    /// Returns whether the rule was written.
    private func write(_ rule: Rule, notifies: Bool) async -> Bool {
        do {
            try await notificationSettings.setCustomPushRule(ruleId: rule.rawValue,
                                                             ruleKind: .underride,
                                                             actions: rule.actions(notifies: notifies),
                                                             conditions: rule.conditions)
            return true
        } catch {
            MXLog.error("Failed writing the push rule \(rule.rawValue): \(error)")
            return false
        }
    }
    
    /// Older clients can leave different defaults for encrypted and unencrypted chats, which the settings show as All messages.
    private func isAllMessagesDefault(isOneToOne: Bool) async -> Bool {
        let encryptedMode = await notificationSettings.getDefaultRoomNotificationMode(isEncrypted: true, isOneToOne: isOneToOne)
        let unencryptedMode = await notificationSettings.getDefaultRoomNotificationMode(isEncrypted: false, isOneToOne: isOneToOne)
        return encryptedMode == .allMessages || unencryptedMode == .allMessages
    }
}

/// The identifiers, conditions and actions are shared with the Android app, which writes the same rules.
private enum Rule: String, CaseIterable {
    case oneToOne = "global.gua.sticker_one_to_one"
    case group = "global.gua.sticker_group"
    
    var conditions: [PushCondition] {
        [.eventMatch(key: "type", pattern: StickerMessageContent.eventType),
         .roomMemberCount(prefix: self == .oneToOne ? .eq : .gt, count: 2)]
    }
    
    /// The ones the SDK gives the rules for messages.
    func actions(notifies: Bool) -> [Action] {
        notifies ? [.notify, .setTweak(value: .sound(value: "default"))] : []
    }
    
    func isStored(in rawPushRules: String, notifies: Bool) -> Bool {
        let rules = JSONValue(jsonString: rawPushRules)?.objectValue?["global"]?.objectValue?["underride"]?.arrayValue
        guard let rule = rules?.compactMap(\.objectValue).first(where: { $0["rule_id"]?.stringValue == rawValue }) else {
            return false
        }
        
        let conditions: JSONValue = .array([.object(["kind": .string("event_match"), "key": .string("type"), "pattern": .string(StickerMessageContent.eventType)]),
                                            .object(["kind": .string("room_member_count"), "is": .string(self == .oneToOne ? "2" : ">2")])])
        let actions: JSONValue = .array(notifies ? [.string("notify"), .object(["set_tweak": .string("sound"), "value": .string("default")])] : [])
        return rule["conditions"] == conditions && rule["actions"] == actions
    }
}
