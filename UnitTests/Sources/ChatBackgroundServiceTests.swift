//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
final class ChatBackgroundServiceTests {
    private let roomID = "!room:gua.global"
    private let clientActions = PassthroughSubject<ClientProxyAction, Never>()
    private let reachability = CurrentValueSubject<HomeserverReachability, Never>(.reachable)
    private let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    
    private var roomStateClient: RoomStateClientMock!
    private var cache: InMemoryChatBackgroundCache!
    private var roomProxy: JoinedRoomProxyMock!
    private var clientProxy: ClientProxyMock!
    private var service: ChatBackgroundService!
    
    init() throws {
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        roomStateClient = RoomStateClientMock()
        roomStateClient.chatBackgroundRoomIDReturnValue = .notFound
        cache = InMemoryChatBackgroundCache()
        roomProxy = JoinedRoomProxyMock(.init(id: roomID))
        roomProxy.sendStateEventTypeStateKeyContentReturnValue = .success("$sent")
        clientProxy = ClientProxyMock(.init())
        clientProxy.actionsPublisher = clientActions.eraseToAnyPublisher()
        clientProxy.homeserverReachabilityPublisher = reachability.asCurrentValuePublisher()
        service = ChatBackgroundService(clientProxy: clientProxy,
                                        roomStateClient: roomStateClient,
                                        cache: cache,
                                        defaultThemeSetting: DefaultChatThemeSetting(clientProxy: clientProxy,
                                                                                     cache: cache,
                                                                                     localPhotoStore: ChatBackgroundLocalPhotoStore(sessionDataDirectory: sessionDirectory)))
    }
    
    deinit {
        try? FileManager.default.removeItem(at: sessionDirectory)
    }
    
    @Test
    func cachedBackgroundIsEmittedFirst() {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$cached", timestamp: 10)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)))
        #expect(service.themePublisher(roomID: "!other:gua.global").value == .stock)
    }
    
    @Test
    func serverStateReplacesTheCacheWhateverItsTimestamp() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$cached", timestamp: 500)
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(stored(.preset(.mint), eventID: "$server", timestamp: 100))
        
        await service.refresh(roomID: roomID)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.mint)))
        #expect(cache.saved.last?.roomID == roomID)
        #expect(cache.saved.last?.value.eventID == "$server")
    }
    
    @Test
    func notFoundMeansNoBackground() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$cached", timestamp: 10)
        roomStateClient.chatBackgroundRoomIDReturnValue = .notFound
        
        await service.refresh(roomID: roomID)
        
        #expect(service.themePublisher(roomID: roomID).value == .stock)
    }
    
    @Test
    func serverErrorsKeepTheCache() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$cached", timestamp: 10)
        
        for error in [ClientServerError.server(status: 500), .unauthorized, .transport(URLError(.notConnectedToInternet))] {
            roomStateClient.chatBackgroundRoomIDReturnValue = .failed(error)
            await service.refresh(roomID: roomID)
            #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)), "\(error)")
        }
        #expect(cache.saved.isEmpty)
    }
    
    @Test
    func failedReadIsTriedAgainAfterTheNextSyncUpdate() async throws {
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.unauthorized)
        await service.refresh(roomID: roomID)
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(stored(.preset(.mint), eventID: "$server", timestamp: 100))
        
        clientActions.send(.receivedSyncUpdate)
        try await waitUntil { self.service.themePublisher(roomID: self.roomID).value == self.theme(.preset(.mint)) }
        
        #expect(roomStateClient.chatBackgroundRoomIDReceivedInvocations == [roomID, roomID])
    }
    
    @Test
    func failedReadIsTriedAgainOnceTheServerIsReachable() async throws {
        reachability.send(.unreachable)
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.transport(URLError(.notConnectedToInternet)))
        await service.refresh(roomID: roomID)
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(stored(.preset(.mint), eventID: "$server", timestamp: 100))
        
        reachability.send(.unreachable)
        try await Task.sleep(for: .milliseconds(200))
        #expect(roomStateClient.chatBackgroundRoomIDCallsCount == 1)
        
        reachability.send(.reachable)
        try await waitUntil { self.service.themePublisher(roomID: self.roomID).value == self.theme(.preset(.mint)) }
        #expect(roomStateClient.chatBackgroundRoomIDCallsCount == 2)
    }
    
    @Test
    func readThatKeepsFailingIsNotRepeatedForEveryUpdate() async throws {
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.server(status: 500))
        await service.refresh(roomID: roomID)
        
        for _ in 0..<10 {
            clientActions.send(.receivedSyncUpdate)
            reachability.send(.reachable)
        }
        try await waitUntil { self.roomStateClient.chatBackgroundRoomIDCallsCount >= 2 }
        
        clientActions.send(.receivedSyncUpdate)
        try await Task.sleep(for: .milliseconds(200))
        #expect(roomStateClient.chatBackgroundRoomIDCallsCount == 2)
    }
    
    @Test
    func answeredReadIsNotRepeated() async throws {
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.unauthorized)
        await service.refresh(roomID: roomID)
        
        // The server refuses someone who has left the chat.
        for result in [RoomStateReadResult.notFound, .failed(.server(status: 403))] {
            roomStateClient.chatBackgroundRoomIDReturnValue = result
            await service.refresh(roomID: roomID)
            let callsCount = roomStateClient.chatBackgroundRoomIDCallsCount
            
            clientActions.send(.receivedSyncUpdate)
            try await Task.sleep(for: .milliseconds(200))
            #expect(roomStateClient.chatBackgroundRoomIDCallsCount == callsCount, "\(result)")
        }
    }
    
    @Test
    func readingTheServerKeepsAnUnchangedChatInTheCache() async {
        let value = stored(.preset(.sky), eventID: "$server", timestamp: 100)
        cache.values[roomID] = value
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(value)
        
        await service.refresh(roomID: roomID)
        
        #expect(cache.saved.map(\.value) == [value])
    }
    
    @Test
    func newerTimelineEventIsApplied() {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$old", timestamp: 100)
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$new", timestamp: 200, contentJSON: theme(.preset(.ocean)).contentJSON)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.ocean)))
        #expect(cache.saved.last?.value.timestamp == 200)
    }
    
    @Test
    func olderTimelineEventIsIgnored() {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 200)
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$older", timestamp: 100, contentJSON: theme(.preset(.ocean)).contentJSON)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)))
        #expect(cache.saved.isEmpty)
    }
    
    @Test
    func timelineRemovalClearsTheBackground() {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 100)
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$removed", timestamp: 200, contentJSON: "{}")
        
        #expect(service.themePublisher(roomID: roomID).value == .stock)
    }
    
    @Test
    func sendAppliesALocalEchoStampedAfterTheCurrentValue() async throws {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        
        let result = await service.set(.theme(theme(.preset(.night))), roomProxy: roomProxy)
        
        #expect(throws: Never.self) { try result.get() }
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.type == "global.gua.room.background")
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.stateKey == "")
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == theme(.preset(.night)).contentJSON)
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.night)))
        let echo = try #require(cache.saved.last?.value)
        #expect(echo.eventID == "$sent")
        #expect(echo.timestamp == 1001)
    }
    
    @Test
    func sendAfterTheLargestTimestampKeepsIt() async throws {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: UInt64.max)
        
        try await service.set(.theme(theme(.preset(.night))), roomProxy: roomProxy).get()
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.night)))
        #expect(cache.saved.last?.value.timestamp == UInt64.max)
    }
    
    @Test
    func localEchoIsReplacedByItsOwnTimelineEvent() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        _ = await service.set(.theme(theme(.preset(.night))), roomProxy: roomProxy)
        
        // The server's timestamp can be lower than the local echo's, and the event must still win.
        service.handleTimelineEvent(roomID: roomID, eventID: "$sent", timestamp: 900, contentJSON: theme(.preset(.night)).contentJSON)
        #expect(cache.saved.last?.value.timestamp == 900)
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$between", timestamp: 950, contentJSON: theme(.preset(.sand)).contentJSON)
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.sand)))
    }
    
    @Test
    func anOlderCopyOfAnEventDoesNotUndoItsRedaction() async {
        cache.values[roomID] = stored(.preset(.sky), eventID: "$event", timestamp: 1000)
        let redacted = ChatBackgroundStoredValue(contentJSON: ChatBackground.removedContent, eventID: "$event", timestamp: 1000)
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(redacted)
        await service.refresh(roomID: roomID)
        #expect(service.themePublisher(roomID: roomID).value == .stock)
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$event", timestamp: 1000, contentJSON: theme(.preset(.sky)).contentJSON)
        
        #expect(service.themePublisher(roomID: roomID).value == .stock)
        #expect(cache.saved.map(\.value) == [redacted])
    }
    
    @Test
    func failedSendChangesNothing() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        roomProxy.sendStateEventTypeStateKeyContentReturnValue = .failure(.sdkError(RoomProxyMockError.generic))
        
        let result = await service.set(.theme(theme(.preset(.night))), roomProxy: roomProxy)
        
        guard case .failure = result else {
            Issue.record("The send should fail")
            return
        }
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)))
        #expect(cache.saved.isEmpty)
    }
    
    @Test
    func removeSendsEmptyContent() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        
        _ = await service.set(.remove, roomProxy: roomProxy)
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == "{}")
        #expect(service.themePublisher(roomID: roomID).value == .stock)
    }
    
    @Test
    func unconfirmedSendOutlivesAServerReplyReadBeforeIt() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        let reply = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        let roomProxy: JoinedRoomProxyMock = roomProxy
        roomStateClient.chatBackgroundRoomIDClosure = { [service] _ in
            _ = await service?.set(.theme(ChatTheme(wallpaper: .preset(.night))), roomProxy: roomProxy)
            return .found(reply)
        }
        
        await service.refresh(roomID: roomID)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.night)))
    }
    
    @Test
    func newerTimelineEventOutlivesAServerReplyReadBeforeIt() async {
        let reply = stored(.preset(.aurora), eventID: "$older", timestamp: 1000)
        let newer = theme(.preset(.lavender)).contentJSON
        roomStateClient.chatBackgroundRoomIDClosure = { [service, roomID] _ in
            service?.handleTimelineEvent(roomID: roomID, eventID: "$newer", timestamp: 2000, contentJSON: newer)
            return .found(reply)
        }
        
        await service.refresh(roomID: roomID)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.lavender)))
    }
    
    @Test
    func serverReplyWinsOverAnOlderTimelineEventSeenWhileReading() async {
        let reply = stored(.preset(.graphite), eventID: "$newer", timestamp: 2000)
        let older = theme(.preset(.lavender)).contentJSON
        roomStateClient.chatBackgroundRoomIDClosure = { [service, roomID] _ in
            service?.handleTimelineEvent(roomID: roomID, eventID: "$older", timestamp: 1000, contentJSON: older)
            return .found(reply)
        }
        
        await service.refresh(roomID: roomID)
        
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.graphite)))
    }
    
    @Test
    func cacheKeepsTheMostRecentlyUsedRoomsOnDisk() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        
        let diskCache = ChatBackgroundCache(directory: directory)
        for index in 0...ChatBackgroundCache.maxRooms {
            diskCache.save(stored(.preset(.mint), eventID: "$\(index)", timestamp: UInt64(index)), roomID: "!\(index):gua.global")
        }
        diskCache.save(stored(.preset(.sky), eventID: "$again", timestamp: 1), roomID: "!1:gua.global")
        
        let loaded = diskCache.load()
        #expect(loaded.count == ChatBackgroundCache.maxRooms)
        #expect(loaded["!0:gua.global"] == nil)
        #expect(loaded["!1:gua.global"]?.eventID == "$again")
        
        diskCache.waitForPendingWrites()
        let reloaded = ChatBackgroundCache(directory: directory).load()
        #expect(reloaded.count == ChatBackgroundCache.maxRooms)
        #expect(reloaded["!1:gua.global"]?.eventID == "$again")
    }
    
    @Test
    func bubbleIsSentWithTheWallpaper() async {
        let theme = ChatTheme(wallpaper: .preset(.dusk), bubble: .orange)
        
        _ = await service.set(.theme(theme), roomProxy: roomProxy)
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"orange","kind":"preset","preset":"dusk","v":1}"#)
        #expect(service.themePublisher(roomID: roomID).value == theme)
    }
    
    @Test
    func bubbleChangeKeepsAnArtworkThisBuildDoesNotKnow() async throws {
        let stored = #"{"art":"future-artwork","bubble":"blue","fallback_preset":"night","kind":"art","v":1}"#
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(ChatBackgroundStoredValue(contentJSON: stored, eventID: "$current", timestamp: 1000))
        await service.refresh(roomID: roomID)
        #expect(!service.isThemeUnderstood(roomID: roomID))
        
        try await service.set(.bubbles(ChatBubblePair(.green, dark: .pink)), roomProxy: roomProxy).get()
        
        let sent = #"{"art":"future-artwork","bubble":"green","bubble_dark":"pink","fallback_preset":"night","kind":"art","v":1}"#
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == sent)
        
        try await service.set(.bubbles(.standard), roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"art":"future-artwork","fallback_preset":"night","kind":"art","v":1}"#)
    }
    
    @Test
    func wallpaperChoiceKeepsABubbleThisBuildDoesNotKnow() async throws {
        let stored = #"{"bubble":"magenta","kind":"preset","preset":"aurora","v":1}"#
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(ChatBackgroundStoredValue(contentJSON: stored, eventID: "$current", timestamp: 1000))
        
        try await service.set(.wallpaper(.preset(.mint)), roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"magenta","kind":"preset","preset":"mint","v":1}"#)
    }
    
    @Test(arguments: zip([ChatThemeEdit.bubbles(ChatBubblePair(.green)), .wallpaper(.preset(.mint))],
                         [ChatTheme(wallpaper: .preset(.ocean), bubble: .green), ChatTheme(wallpaper: .preset(.mint), bubble: .teal)]))
    func partialChangeStartsFromTheThemeOnTheServer(edit: ChatThemeEdit, expected: ChatTheme) async throws {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$old", timestamp: 1000)
        let current = ChatTheme(wallpaper: .preset(.ocean), bubble: .teal)
        roomStateClient.chatBackgroundRoomIDReturnValue = .found(ChatBackgroundStoredValue(contentJSON: current.contentJSON, eventID: "$current", timestamp: 2000))
        
        try await service.set(edit, roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == expected.contentJSON)
        #expect(service.themePublisher(roomID: roomID).value == expected)
    }
    
    @Test(arguments: [ChatThemeEdit.bubbles(ChatBubblePair(.green)), .wallpaper(.preset(.mint))])
    func partialChangeIsNotSentWhenTheServerCannotBeRead(edit: ChatThemeEdit) async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.transport(URLError(.timedOut)))
        
        let result = await service.set(edit, roomProxy: roomProxy)
        
        #expect(result.isFailure)
        #expect(!roomProxy.sendStateEventTypeStateKeyContentCalled)
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)))
    }
    
    @Test
    func partialChangeIsSentOnceTheExpiredAccessTokenIsRenewed() async throws {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$old", timestamp: 1000)
        let renewedReply = RoomStateReadResult.found(stored(.preset(.ocean), eventID: "$current", timestamp: 2000))
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.unauthorized)
        let capabilities = HomeserverCapabilitiesProxyMock()
        capabilities.refreshClosure = { [roomStateClient] in
            roomStateClient?.chatBackgroundRoomIDReturnValue = renewedReply
        }
        clientProxy.capabilities = capabilities
        
        try await service.set(.bubbles(ChatBubblePair(.green)), roomProxy: roomProxy).get()
        
        let expected = ChatTheme(wallpaper: .preset(.ocean), bubble: .green)
        #expect(roomProxy.sendStateEventTypeStateKeyContentCallsCount == 1)
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == expected.contentJSON)
        #expect(service.themePublisher(roomID: roomID).value == expected)
    }
    
    @Test
    func partialChangeIsNotSentWhenTheAccessTokenCannotBeRenewed() async {
        cache.values[roomID] = stored(.preset(.aurora), eventID: "$current", timestamp: 1000)
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.unauthorized)
        let capabilities = HomeserverCapabilitiesProxyMock()
        clientProxy.capabilities = capabilities
        
        let result = await service.set(.bubbles(ChatBubblePair(.green)), roomProxy: roomProxy)
        
        #expect(result.isFailure)
        #expect(!roomProxy.sendStateEventTypeStateKeyContentCalled)
        #expect(capabilities.refreshCallsCount == 1)
        #expect(roomStateClient.chatBackgroundRoomIDCallsCount == 2)
        #expect(service.themePublisher(roomID: roomID).value == theme(.preset(.aurora)))
    }
    
    @Test(arguments: [ChatThemeEdit.theme(ChatTheme(wallpaper: .preset(.night))), .remove])
    func wholeThemeIsSentWithoutReadingTheServer(edit: ChatThemeEdit) async throws {
        roomStateClient.chatBackgroundRoomIDReturnValue = .failed(.transport(URLError(.timedOut)))
        
        try await service.set(edit, roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentCalled)
        #expect(!roomStateClient.chatBackgroundRoomIDCalled)
    }
    
    @Test
    func photoThatIsNotUploadedIsNeverSent() async {
        var photo = ChatBackground.Photo.mock
        photo.url = sessionDirectory.appending(path: "photo.jpg").absoluteString
        
        let result = await service.set(.wallpaper(.photo(photo)), roomProxy: roomProxy)
        
        #expect(result.isFailure)
        #expect(!roomProxy.sendStateEventTypeStateKeyContentCalled)
        #expect(service.themePublisher(roomID: roomID).value == .stock)
    }
    
    @Test
    func bubbleChangeInAChatFollowingTheDefaultLeavesOutTheLocalDefaultPhoto() async throws {
        try await service.setDefaultTheme(.theme(ChatTheme(wallpaper: .preset(.forest), bubble: .purple))).get()
        try await service.setLocalDefaultPhoto(.init(data: Data(repeating: 1, count: 16), width: 3, height: 4, blurhash: nil), dim: 0, alignX: 0.5, alignY: 0.5).get()
        
        try await service.set(.bubbles(ChatBubblePair(.green)), roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"green","kind":"none","v":1}"#)
    }
    
    @Test
    func bubbleChangeInAChatFollowingTheDefaultStartsFromIt() async throws {
        try await service.setDefaultTheme(.theme(ChatTheme(wallpaper: .preset(.forest), bubble: .purple))).get()
        
        try await service.set(.bubbles(ChatBubblePair(.green)), roomProxy: roomProxy).get()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"green","kind":"preset","preset":"forest","v":1}"#)
    }
    
    @Test
    func contentThisBuildShowsAsNoThemeIsStillTheChatsOwn() async throws {
        #expect(!service.hasOwnTheme(roomID: roomID))
        
        service.handleTimelineEvent(roomID: roomID, eventID: "$hologram", timestamp: 1000, contentJSON: #"{"kind":"hologram","v":1}"#)
        #expect(service.themePublisher(roomID: roomID).value == .stock)
        #expect(service.hasOwnTheme(roomID: roomID))
        
        try await service.set(.remove, roomProxy: roomProxy).get()
        #expect(!service.hasOwnTheme(roomID: roomID))
    }
    
    @Test
    func theDefaultCountsAsAPhotoWhileThisDeviceShowsItsOwn() async throws {
        try await service.setDefaultTheme(.theme(ChatTheme(wallpaper: .preset(.forest), bubble: .purple))).get()
        #expect(!service.isDefaultThemePhoto)
        
        try await service.setLocalDefaultPhoto(.init(data: Data(repeating: 1, count: 16), width: 3, height: 4, blurhash: nil), dim: 0, alignX: 0.5, alignY: 0.5).get()
        #expect(service.isDefaultThemePhoto)
    }
    
    @Test
    func defaultThemeIsStoredInAccountData() async throws {
        let theme = ChatTheme(wallpaper: .preset(.forest), bubble: .green)
        
        try await service.setDefaultTheme(.theme(theme)).get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.type == "global.gua.chat_theme")
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == theme.contentJSON)
        #expect(service.defaultThemePublisher.value == theme)
        #expect(service.themePublisher(roomID: roomID).value == .stock)
    }
    
    private func theme(_ wallpaper: ChatBackground) -> ChatTheme {
        ChatTheme(wallpaper: wallpaper)
    }
    
    private func stored(_ wallpaper: ChatBackground, eventID: String?, timestamp: UInt64) -> ChatBackgroundStoredValue {
        ChatBackgroundStoredValue(contentJSON: theme(wallpaper).contentJSON, eventID: eventID, timestamp: timestamp)
    }
}

@MainActor
final class InMemoryChatBackgroundCache: ChatBackgroundCacheProtocol {
    var values: [String: ChatBackgroundStoredValue] = [:]
    private(set) var saved: [(roomID: String, value: ChatBackgroundStoredValue)] = []
    var defaultTheme: String?
    private(set) var savedDefaultThemes: [String] = []
    
    func load() -> [String: ChatBackgroundStoredValue] {
        values
    }
    
    func save(_ value: ChatBackgroundStoredValue, roomID: String) {
        saved.append((roomID, value))
    }
    
    func loadDefaultTheme() -> String? {
        defaultTheme
    }
    
    func saveDefaultTheme(_ contentJSON: String) {
        defaultTheme = contentJSON
        savedDefaultThemes.append(contentJSON)
    }
}
