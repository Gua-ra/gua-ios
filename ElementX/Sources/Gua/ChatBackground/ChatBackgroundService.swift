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
    
    /// Reads the server's state, which replaces the current value unless something newer arrived meanwhile.
    /// A failed read is tried again after the next sync update or once the server is reachable.
    func refresh(roomID: String) async
    
    /// Applies only if newer than the current theme, so old events reached by scrolling back are ignored.
    func handleTimelineEvent(roomID: String, eventID: String, timestamp: UInt64, contentJSON: String)
    
    /// A photo must be uploaded first.
    func set(_ edit: ChatThemeEdit, roomProxy: JoinedRoomProxyProtocol) async -> Result<Void, RoomProxyError>
    
    var defaultThemePublisher: CurrentValuePublisher<ChatTheme, Never> { get }
    
    var isDefaultThemeUnderstood: Bool { get }
    
    var isDefaultThemePhoto: Bool { get }
    
    /// Shows the result at once and restores the previous theme if the write fails. A photo must be uploaded first.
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
        /// Counts changes from this device and the timeline, so a server reply in flight meanwhile can tell it is stale.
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
    /// Chats whose last read failed.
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
        
        // By the time a sync succeeds the SDK has renewed an expired access token.
        let syncUpdates = clientProxy.actionsPublisher.filter(\.isSyncUpdate).map { _ in }
        // Repeated values count: an app opened offline already reports `.reachable`.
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
                // A copy of the same event can predate its redaction, so only its server timestamp is taken.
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
        // The whole theme is sent, so an old copy would undo what someone else changed.
        if edit.isPartial, case .failure(let error) = await readThemeRenewingAccessToken(roomID: roomProxy.id) {
            return .failure(.sdkError(error))
        }
        
        let content = edit.content(applyingTo: slot(roomID: roomProxy.id).stored?.contentJSON,
                                   target: .room(defaultContent: defaultThemeSetting.content, showsLocalDefaultPhoto: defaultThemeSetting.showsLocalPhoto))
        
        guard ChatThemeContent.hasOnlyUploadedPhoto(content) else {
            MXLog.error("Refused sending a chat theme with a photo that is not uploaded to \(roomProxy.id)")
            return .failure(.invalidMedia)
        }
        
        switch await roomProxy.sendStateEvent(type: ChatBackground.eventType, stateKey: "", content: content) {
        case .success(let eventID):
            update(roomID: roomProxy.id) { current in
                // Never the device clock: one running ahead would make the next real change look older.
                // Limited, as a cached timestamp can already be the largest number.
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
        
        // The SDK renews an expired access token only while sending a request of its own.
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
            // Forbidden means the user has left the chat, so another read would fail too.
            if case .server(status: 403) = error {
                return .failure(error)
            }
            chatsToReadAgain.insert(roomID)
            return .failure(error)
        }
        
        // The server's state wins whatever its timestamp, and reading it keeps the chat in the cache.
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
