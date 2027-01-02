//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import MatrixRustSDK

// sourcery: AutoMockable
protocol ChatBackgroundServiceProtocol: AnyObject {
    func themePublisher(roomID: String) -> CurrentValuePublisher<ChatTheme, Never>
    
    func isThemeUnderstood(roomID: String) -> Bool
    
    func hasOwnTheme(roomID: String) -> Bool
    
    func refresh(roomID: String) async
    
    func handleTimelineEvent(roomID: String, eventID: String, timestamp: UInt64, contentJSON: String)
    
    func set(_ edit: ChatThemeEdit, roomProxy: JoinedRoomProxyProtocol) async -> Result<Void, RoomProxyError>
    
    var defaultThemePublisher: CurrentValuePublisher<ChatTheme, Never> { get }
    
    var isDefaultThemeUnderstood: Bool { get }
    
    var isDefaultThemePhoto: Bool { get }
    
    func setDefaultTheme(_ edit: ChatThemeEdit) async -> Result<Void, ClientProxyError>
    
    func setLocalDefaultPhoto(_ upload: ChatBackgroundPhotoUpload, dim: Double, alignX: Double, alignY: Double) async -> Result<Void, ChatBackgroundLocalPhotoError>
}

extension StateEventType {
    static let guaChatBackground = stateEventTypeFromString(s: ChatBackground.eventType)
}

@MainActor
final class ChatBackgroundService: ChatBackgroundServiceProtocol {
    private struct Slot {
        var stored: ChatBackgroundStoredValue?
        var localRevision = 0
        var pendingEventID: String?
        
        func outlives(_ reply: ChatBackgroundStoredValue) -> Bool {
            guard let stored, stored.eventID != reply.eventID else { return false }
            return (pendingEventID != nil && stored.eventID == pendingEventID) || stored.timestamp > reply.timestamp
        }
    }
    
    private let clientProxy: ClientProxyProtocol
    private let roomStateClient: RoomStateClientProtocol
    private let cache: ChatBackgroundCacheProtocol
    private let defaultThemeSetting: DefaultChatThemeSetting
    
    private lazy var cachedValues = cache.load()
    private var slots: [String: Slot] = [:]
    private var subjects: [String: CurrentValueSubject<ChatTheme, Never>] = [:]
    private var chatsToReadAgain: Set<String> = []
    
    private var cancellables = Set<AnyCancellable>()
    
    init(clientProxy: ClientProxyProtocol,
         roomStateClient: RoomStateClientProtocol,
         cache: ChatBackgroundCacheProtocol,
         defaultThemeSetting: DefaultChatThemeSetting) {
        self.clientProxy = clientProxy
        self.roomStateClient = roomStateClient
        self.cache = cache
        self.defaultThemeSetting = defaultThemeSetting
        
        // A successful sync implies that the SDK has refreshed an expired access token.
        let syncUpdates = clientProxy.actionsPublisher.filter(\.isSyncUpdate).map { _ in }
        // Do not apply `removeDuplicates()`. The publisher starts as `.reachable` even if the app launches offline.
        let reconnections = clientProxy.homeserverReachabilityPublisher.filter { $0 == .reachable }.map { _ in }
        syncUpdates.merge(with: reconnections)
            .filter { [weak self] in self?.chatsToReadAgain.isEmpty == false }
            .throttle(for: .seconds(5), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.readFailedChatsAgain() }
            .store(in: &cancellables)
    }
    
    func themePublisher(roomID: String) -> CurrentValuePublisher<ChatTheme, Never> {
        subject(roomID: roomID).asCurrentValuePublisher()
    }
    
    var defaultThemePublisher: CurrentValuePublisher<ChatTheme, Never> {
        defaultThemeSetting.themePublisher
    }
    
    var isDefaultThemeUnderstood: Bool {
        ChatThemeContent.isUnderstood(defaultThemeSetting.content)
    }
    
    var isDefaultThemePhoto: Bool {
        ChatThemeContent.hasPhoto(defaultThemeSetting.content) || defaultThemeSetting.showsLocalPhoto
    }
    
    func setDefaultTheme(_ edit: ChatThemeEdit) async -> Result<Void, ClientProxyError> {
        await defaultThemeSetting.set(edit)
    }
    
    func setLocalDefaultPhoto(_ upload: ChatBackgroundPhotoUpload, dim: Double, alignX: Double, alignY: Double) async -> Result<Void, ChatBackgroundLocalPhotoError> {
        await defaultThemeSetting.setLocalPhoto(upload, dim: dim, alignX: alignX, alignY: alignY)
    }
    
    func isThemeUnderstood(roomID: String) -> Bool {
        ChatThemeContent.isUnderstood(slot(roomID: roomID).stored?.contentJSON)
    }
    
    func hasOwnTheme(roomID: String) -> Bool {
        ChatThemeContent.hasOwnContent(slot(roomID: roomID).stored?.contentJSON)
    }
    
    func refresh(roomID: String) async {
        _ = await readTheme(roomID: roomID)
    }
    
    func handleTimelineEvent(roomID: String, eventID: String, timestamp: UInt64, contentJSON: String) {
        let candidate = ChatBackgroundStoredValue(contentJSON: contentJSON, eventID: eventID, timestamp: timestamp)
        
        update(roomID: roomID) { current in
            guard let stored = current.stored else {
                return Slot(stored: candidate, localRevision: current.localRevision + 1)
            }
            let accepted = if candidate.eventID == stored.eventID {
                // A copy of the event can predate its redaction. Keep the stored content and update only the timestamp.
                ChatBackgroundStoredValue(contentJSON: stored.contentJSON, eventID: stored.eventID, timestamp: candidate.timestamp)
            } else if candidate.timestamp > stored.timestamp {
                candidate
            } else {
                stored
            }
            guard accepted != stored else { return current }
            return Slot(stored: accepted, localRevision: current.localRevision + 1)
        }
    }
    
    func set(_ edit: ChatThemeEdit, roomProxy: JoinedRoomProxyProtocol) async -> Result<Void, RoomProxyError> {
        // A partial edit rewrites the entire state event. Refetch it first to avoid overwriting another member's change.
        if edit.isPartial, case .failure(let error) = await readThemeRenewingAccessToken(roomID: roomProxy.id) {
            return .failure(.sdkError(error))
        }
        
        let content = edit.content(applyingTo: slot(roomID: roomProxy.id).stored?.contentJSON,
                                   target: .room(defaultContent: defaultThemeSetting.content, showsLocalDefaultPhoto: defaultThemeSetting.showsLocalPhoto))
        
        guard ChatThemeContent.hasOnlyUploadedPhoto(content) else {
            MXLog.error("Refusing to send the chat theme of \(roomProxy.id): the photo has not been uploaded")
            return .failure(.invalidMedia)
        }
        
        switch await roomProxy.sendStateEvent(type: ChatBackground.eventType, stateKey: "", content: content) {
        case .success(let eventID):
            update(roomID: roomProxy.id) { current in
                // Do not use the device clock. If it runs ahead, subsequent changes are ignored as older.
                // The increment is clamped because a cached timestamp can be `UInt64.max`.
                let timestamp = min(current.stored?.timestamp ?? 0, UInt64.max - 1) + 1
                return Slot(stored: ChatBackgroundStoredValue(contentJSON: content, eventID: eventID, timestamp: timestamp),
                            localRevision: current.localRevision + 1,
                            pendingEventID: eventID)
            }
            return .success(())
        case .failure(let error):
            MXLog.error("Failed sending the chat theme of \(roomProxy.id): \(error)")
            return .failure(error)
        }
    }
    
    private func readFailedChatsAgain() {
        for roomID in chatsToReadAgain {
            Task { await refresh(roomID: roomID) }
        }
    }
    
    private func readThemeRenewingAccessToken(roomID: String) async -> Result<Void, ClientServerError> {
        let result = await readTheme(roomID: roomID)
        guard case .failure(.unauthorized) = result else { return result }
        
        // The SDK refreshes an expired access token only when it performs a request itself. Refreshing the capabilities triggers one.
        await clientProxy.capabilities.refresh()
        return await readTheme(roomID: roomID)
    }
    
    private func readTheme(roomID: String) async -> Result<Void, ClientServerError> {
        chatsToReadAgain.remove(roomID)
        let revisionAtStart = slot(roomID: roomID).localRevision
        
        let reply: ChatBackgroundStoredValue
        switch await roomStateClient.chatBackground(roomID: roomID) {
        case .found(let value):
            reply = value
        case .notFound:
            reply = ChatBackgroundStoredValue(contentJSON: ChatBackground.removedContent, eventID: nil, timestamp: 0)
        case .failed(let error):
            // The homeserver returns 403 after the user leaves the room. Do not retry.
            if case .server(status: 403) = error {
                return .failure(error)
            }
            chatsToReadAgain.insert(roomID)
            return .failure(error)
        }
        
        // Server state overrides the cache regardless of its timestamp, unless a newer change was applied while the request was in flight.
        // Unchanged values are saved as well to refresh the room's position in the LRU cache.
        update(roomID: roomID, savingUnchanged: true) { current in
            if current.localRevision != revisionAtStart, current.outlives(reply) {
                return current
            }
            var updated = current
            updated.stored = reply
            updated.pendingEventID = nil
            return updated
        }
        return .success(())
    }
    
    private func slot(roomID: String) -> Slot {
        slots[roomID] ?? Slot(stored: cachedValues[roomID])
    }
    
    private func subject(roomID: String) -> CurrentValueSubject<ChatTheme, Never> {
        if let subject = subjects[roomID] {
            return subject
        }
        let subject = CurrentValueSubject<ChatTheme, Never>(ChatTheme(contentJSON: slot(roomID: roomID).stored?.contentJSON))
        subjects[roomID] = subject
        return subject
    }
    
    private func update(roomID: String, savingUnchanged: Bool = false, transform: (Slot) -> Slot) {
        let current = slot(roomID: roomID)
        let updated = transform(current)
        slots[roomID] = updated
        
        if let stored = updated.stored, savingUnchanged || stored != current.stored {
            cache.save(stored, roomID: roomID)
        }
        
        let theme = ChatTheme(contentJSON: updated.stored?.contentJSON)
        let subject = subject(roomID: roomID)
        if subject.value != theme {
            subject.send(theme)
        }
    }
}
