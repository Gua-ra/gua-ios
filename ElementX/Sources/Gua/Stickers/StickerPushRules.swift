//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation
import MatrixRustSDK

/// Installs push rules for `m.sticker` events, which the default rules do not match. Uses underride rules because
/// their lowest priority preserves per-room settings, including muted rooms.
final class StickerPushRules {
    private let notificationSettings: NotificationSettingsProxyProtocol
    /// Rules written in this session, tracked to avoid repeated writes. The stored rules only update after the next sync,
    /// and the homeserver may normalize them.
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
            guard let rawPushRules = try await notificationSettings.getRawPushRules() else { return }
            
            for rule in Rule.allCases {
                let notifies = await isAllMessagesDefault(isOneToOne: rule == .oneToOne)
                let isUpToDate = writtenRules[rule].map { $0 == notifies } ?? rule.isStored(in: rawPushRules, notifies: notifies)
                
                if !isUpToDate, await write(rule, notifies: notifies) {
                    writtenRules[rule] = notifies
                }
            }
        } catch {
            MXLog.error("Failed reading the push rules: \(error)")
        }
    }
    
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
    
    /// Older clients can set different defaults for encrypted and unencrypted chats.
    private func isAllMessagesDefault(isOneToOne: Bool) async -> Bool {
        let encryptedMode = await notificationSettings.getDefaultRoomNotificationMode(isEncrypted: true, isOneToOne: isOneToOne)
        let unencryptedMode = await notificationSettings.getDefaultRoomNotificationMode(isEncrypted: false, isOneToOne: isOneToOne)
        return encryptedMode == .allMessages || unencryptedMode == .allMessages
    }
}

/// Must match the rules written by the Android app.
private enum Rule: String, CaseIterable {
    case oneToOne = "global.gua.sticker_one_to_one"
    case group = "global.gua.sticker_group"
    
    var conditions: [PushCondition] {
        [.eventMatch(key: "type", pattern: StickerMessageContent.eventType),
         .roomMemberCount(prefix: self == .oneToOne ? .eq : .gt, count: 2)]
    }
    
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
