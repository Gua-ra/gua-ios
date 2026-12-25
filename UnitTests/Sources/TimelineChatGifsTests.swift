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
    
    @Test
    func aGifIsOnScreenUntilTheUserScrollsItOutOfView() throws {
        let first = try makeImage("$first")
        let second = try makeImage("$second")
        makeViewModel(first, second)
        show(second, first)
        chatGifs.clear()
        
        // The panel leaves less of the chat, then a picture is opened over it.
        show(second)
        show()
        show(second, first)
        #expect(chatGifs.entries.isEmpty)
        
        viewModel.context.send(viewAction: .itemsOnScreen([], inViewAfterScrolling: [second.id.uniqueID]))
        show(second, first)
        #expect(chatGifs.entries.map(\.eventID) == ["$first"])
    }
    
    /// Goes through the real timeline, which decides what is in view.
    @Test
    func theTimelineKeepsWhatIsBehindThePanelOnScreen() async throws {
        try makeViewModel((0..<30).map { try makeImage("$\($0)") })
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = makeTimelineController()
        let container = UIViewController()
        container.addChild(controller)
        container.view.addSubview(controller.view)
        controller.didMove(toParent: container)
        window.rootViewController = container
        window.isHidden = false
        defer { window.isHidden = true }
        
        let tableView = try #require(controller.view.subviews.first as? UITableView)
        func rest(atHeight height: CGFloat = 700, row: Int? = nil) {
            controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
            controller.view.layoutIfNeeded()
            if let row {
                tableView.scrollToRow(at: IndexPath(row: row, section: 1), at: .middle, animated: false)
            }
            tableView.layoutIfNeeded()
            controller.scrollViewDidEndDecelerating(tableView)
        }
        
        rest()
        controller.timelineItemsDictionary = viewModel.state.timelineState.itemsDictionary
        try await waitUntil { self.chatGifs.entries.count > 1 }
        try await Task.sleep(for: .milliseconds(200))
        rest()
        #expect(chatGifs.entries.contains { $0.eventID == "$29" })
        chatGifs.clear()
        
        // The panel opens and closes.
        rest(atHeight: 150)
        rest()
        #expect(chatGifs.entries.isEmpty)
        
        rest(row: 29)
        #expect(chatGifs.entries.contains { $0.eventID == "$0" })
        #expect(!chatGifs.entries.contains { $0.eventID == "$29" })
        rest(row: 0)
        #expect(chatGifs.entries.contains { $0.eventID == "$29" })
    }
    
    private func makeTimelineController() -> TimelineTableViewController {
        TimelineTableViewController(coordinator: .init(viewModelContext: viewModel.context),
                                    isScrolledToBottom: .constant(true),
                                    isReadMarkerVisible: .constant(false),
                                    hasNewMessagesAtBottom: .constant(false),
                                    floatingDate: .constant(nil),
                                    scrollToBottomPublisher: .init(),
                                    scrollToFirstItemForDatePublisher: .init(),
                                    scrollToReadMarkerPublisher: .init())
    }
    
    private func show(_ items: ImageRoomTimelineItem...) {
        viewModel.context.send(viewAction: .itemsOnScreen(items.map(\.id.uniqueID), inViewAfterScrolling: nil))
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
        makeViewModel(items, appState: appState, timelineKind: timelineKind, isPublic: isPublic)
    }
    
    private func makeViewModel(_ items: [ImageRoomTimelineItem], appState: UIApplication.State = .active, timelineKind: TimelineKind = .live, isPublic: Bool = false) {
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
        let timelineControllerFactory = TimelineControllerFactoryMock(.init())
        timelineControllerFactory.buildMessageFilteredTimelineControllerFocusAllowedMessageTypesPresentationRoomProxyTimelineItemFactoryMediaProviderReturnValue = .success(TimelineControllerMock(.init(timelineItems: items)))
        
        viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(id: "!family:gua.test", name: "Family", joinRule: isPublic ? .public : .invite)),
                                      timelineController: TimelineControllerMock(.init(timelineKind: timelineKind, timelineItems: items)),
                                      userSession: UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings, stickersAndGifs: stickersAndGifs)),
                                      mediaPlayerProvider: MediaPlayerProviderMock(),
                                      userIndicatorController: UserIndicatorControllerMock(),
                                      appMediator: AppMediatorMock(.init(appState: appState)),
                                      analyticsService: AnalyticsServiceMock(.init()),
                                      emojiProvider: EmojiProvider(userSettings: userSettings),
                                      linkMetadataProvider: LinkMetadataProvider(),
                                      timelineControllerFactory: timelineControllerFactory)
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
