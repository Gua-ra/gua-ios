//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import Foundation
import Testing
import UIKit

/// Which GIFs of an open chat are remembered.
@MainActor
final class TimelineChatGifsTests {
    private let mediaVisibility = CurrentValueSubject<TimelineMediaVisibility, Never>(.always)
    private var clientProxy: ClientProxyMock!
    private var chatGifs: ChatGifs!
    private var viewModel: TimelineViewModel!
    
    @Test
    func onlyTheGifsOnScreenAreRemembered() throws {
        let seen = try makeImage("$seen")
        let photo = try makeImage("$photo", mimeType: "image/jpeg", isAnimated: false)
        let notSeen = try makeImage("$notSeen")
        makeViewModel(seen, photo, notSeen)
        #expect(chatGifs.entries.isEmpty)
        
        show(seen, photo)
        
        #expect(chatGifs.entries.map(\.eventID) == ["$seen"])
        #expect(chatGifs.entries.map(\.roomID) == ["!family:gua.test"])
        #expect(!clientProxy.setAccountDataTypeContentCalled)
    }
    
    @Test
    func nothingIsRememberedWhileTheAppIsNotInFront() throws {
        let gif = try makeImage("$gif")
        makeViewModel(gif, appState: .inactive)
        
        show(gif)
        
        #expect(chatGifs.entries.isEmpty)
    }
    
    @Test
    func theListOfPinnedMessagesIsNotTheChat() throws {
        let gif = try makeImage("$gif")
        makeViewModel(gif, timelineKind: .pinned)
        
        show(gif)
        
        #expect(chatGifs.entries.isEmpty)
    }
    
    @Test
    func hiddenMediaIsNotRememberedEvenWhenItIsRevealedByHand() async throws {
        mediaVisibility.send(.never)
        let received = try makeImage("$received")
        let sent = try makeImage("$sent", isOutgoing: true)
        makeViewModel(received, sent)
        
        show(received, sent)
        viewModel.context.send(viewAction: .mediaTapped(itemID: received.id))
        show(received, sent)
        #expect(chatGifs.entries.isEmpty)
        
        mediaVisibility.send(.always)
        try await waitUntil { !self.viewModel.state.hideTimelineMedia }
        show(received, sent)
        #expect(chatGifs.entries.map(\.eventID) == ["$received", "$sent"])
        
        mediaVisibility.send(.never)
        try await waitUntil { self.viewModel.state.hideTimelineMedia }
        show()
        show(received)
        #expect(chatGifs.entries.map(\.eventID) == ["$received", "$sent"])
    }
    
    @Test
    func aPublicChatFollowsTheSettingForPrivateChats() throws {
        mediaVisibility.send(.privateOnly)
        let gif = try makeImage("$gif")
        
        makeViewModel(gif, isPublic: true)
        show(gif)
        #expect(chatGifs.entries.isEmpty)
        
        makeViewModel(gif)
        show(gif)
        #expect(chatGifs.entries.map(\.eventID) == ["$gif"])
    }
    
    private func show(_ items: ImageRoomTimelineItem...) {
        viewModel.context.send(viewAction: .itemsOnScreen(items.map(\.id.uniqueID)))
    }
    
    private func makeImage(_ eventID: String, mimeType: String = "image/webp", isAnimated: Bool = true, isOutgoing: Bool = false) throws -> ImageRoomTimelineItem {
        let source = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/gif")), mimeType: mimeType)
        return ImageRoomTimelineItem(id: .event(uniqueID: .init(eventID), eventOrTransactionID: .eventID(eventID)),
                                     timestamp: .mock,
                                     isOutgoing: isOutgoing,
                                     isEditable: false,
                                     canBeRepliedTo: true,
                                     sender: .init(id: "@bob:gua.test"),
                                     content: .init(filename: "cat.webp",
                                                    imageInfo: ImageInfoProxy(source: source, width: 200, height: 100, mimeType: mimeType, fileSize: 1000, isAnimated: isAnimated),
                                                    thumbnailInfo: nil))
    }
    
    private func makeViewModel(_ items: ImageRoomTimelineItem..., appState: UIApplication.State = .active, timelineKind: TimelineKind = .live, isPublic: Bool = false) {
        clientProxy = ClientProxyMock(.init())
        clientProxy.timelineMediaVisibilityPublisher = mediaVisibility.asCurrentValuePublisher()
        let appSettings = AppSettings.volatile()
        let userSettings = appSettings.userSettings(for: "@me:gua.test")
        // Never created, so nothing is left on disk.
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        let stickersAndGifs = StickersAndGifs(clientProxy: clientProxy,
                                              appSettings: appSettings,
                                              sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"),
                                                                                     cacheDirectory: directory.appending(path: "cache")),
                                              gifProviders: GifProvidersMock([GifProviderMock()]),
                                              packClient: packClient)
        chatGifs = stickersAndGifs.chatGifs
        
        viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(id: "!family:gua.test", name: "Family", joinRule: isPublic ? .public : .invite)),
                                      timelineController: TimelineControllerMock(.init(timelineKind: timelineKind, timelineItems: items)),
                                      userSession: UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings, stickersAndGifs: stickersAndGifs)),
                                      mediaPlayerProvider: MediaPlayerProviderMock(),
                                      userIndicatorController: UserIndicatorControllerMock(),
                                      appMediator: AppMediatorMock(.init(appState: appState)),
                                      analyticsService: AnalyticsServiceMock(.init()),
                                      emojiProvider: EmojiProvider(userSettings: userSettings),
                                      linkMetadataProvider: LinkMetadataProvider(),
                                      timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
