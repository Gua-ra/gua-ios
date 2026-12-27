//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
final class ChatGifsTests {
    private let directories: SessionDirectories
    private let clientProxy = ClientProxyMock(.init())
    private let gifProviders = CurrentValueSubject<[GifProvider], Never>([GifProviderMock()])
    private let gifProvidersMock = GifProvidersMock()
    private var readings: [String: ChatGifReading] = [:]
    private var chatGifs: ChatGifs!
    /// Stands for the open timeline of a chat.
    private var chat = NSObject()
    
    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ChatGifsTests-\(UUID().uuidString)")
        directories = SessionDirectories(dataDirectory: directory.appending(path: "data"), cacheDirectory: directory.appending(path: "cache"))
        try FileManager.default.createDirectory(at: directories.dataDirectory, withIntermediateDirectories: true)
        gifProvidersMock.underlyingProvidersPublisher = gifProviders.asCurrentValuePublisher()
        clientProxy.readChatGifClosure = { [weak self] entry in
            self?.reading(of: entry) ?? .unavailable
        }
        chatGifs = makeChatGifs()
    }
    
    deinit {
        try? FileManager.default.removeItem(at: directories.dataDirectory.deletingLastPathComponent())
    }
    
    @Test
    func theNewestComesFirstAndSurvivesARelaunch() async {
        chatGifs.didShow([entry("b"), entry("a")], in: chat)
        chatGifs.didScroll(to: [], in: chat)
        chatGifs.didShow([entry("c")], in: chat)
        chatGifs.didScroll(to: [], in: chat)
        chatGifs.didShow([entry("a")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["a", "c", "b"])
        
        SessionFile(url: directories.dataDirectory).waitForWrites()
        chatGifs = makeChatGifs()
        
        #expect(chatGifs.entries.map(\.eventID) == ["a", "c", "b"])
        #expect(await page().gifs.map(\.entry.eventID) == ["a", "c", "b"])
    }
    
    @Test
    func onlyThreeHundredAreKept() {
        for index in 0..<(ChatGifs.maxEntries + 5) {
            chatGifs.didShow([entry("\(index)")], in: chat)
        }
        
        #expect(chatGifs.entries.count == 300)
        #expect(chatGifs.entries.first?.eventID == "304")
        #expect(chatGifs.entries.last?.eventID == "5")
    }
    
    @Test
    func onlyWhereItWasSeenIsStored() throws {
        chatGifs.didShow([entry("a", width: 200, height: 100)], in: chat)
        chatGifs.hideRoom(id: "!other:gua.test")
        SessionFile(url: directories.dataDirectory).waitForWrites()
        
        let files = try FileManager.default.contentsOfDirectory(at: directories.dataDirectory, includingPropertiesForKeys: nil)
        let file = try #require(files.first)
        #expect(files.count == 1)
        let contents = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(Set(contents.keys) == ["entries", "hiddenRoomIDs"])
        #expect(contents["hiddenRoomIDs"] as? [String] == ["!other:gua.test"])
        let entries = try #require(contents["entries"] as? [[String: Any]])
        #expect(entries.map { Set($0.keys) } == [["roomID", "eventID", "lastSeen", "width", "height"]])
    }
    
    @Test
    func aMessageThatIsGoneIsForgotten() async {
        chatGifs.didShow([entry("deleted"), entry("a")], in: chat)
        readings["deleted"] = .gone
        
        #expect(await page().gifs.map(\.entry.eventID) == ["a"])
        #expect(chatGifs.entries.map(\.eventID) == ["a"])
    }
    
    @Test
    func aFailureForgetsNothing() async {
        chatGifs.didShow([entry("a"), entry("b")], in: chat)
        readings = ["a": .unavailable, "b": .unavailable]
        
        let page = await page()
        #expect(page.gifs.isEmpty)
        #expect(page.isUnavailable)
        #expect(chatGifs.entries.count == 2)
        
        readings["b"] = nil
        #expect(await self.page().gifs.map(\.entry.eventID) == ["b"])
        #expect(chatGifs.entries.count == 2)
    }
    
    @Test
    func hiddenMediaIsLeftOutAndComesBack() async {
        chatGifs.didShow([entry("a"), entry("b")], in: chat)
        readings["a"] = .hidden
        #expect(await page().gifs.map(\.entry.eventID) == ["b"])
        
        readings["a"] = nil
        #expect(await page().gifs.map(\.entry.eventID) == ["a", "b"])
    }
    
    @Test
    func aHiddenChatIsForgottenUntilItIsShownAgain() {
        chatGifs.didShow([entry("a", roomID: "!work:gua.test"), entry("b")], in: chat)
        
        chatGifs.hideRoom(id: "!work:gua.test")
        chatGifs.didShow([entry("c", roomID: "!work:gua.test"), entry("b")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["b"])
        #expect(chatGifs.hiddenRoomsCount == 1)
        
        chatGifs.clear()
        #expect(chatGifs.hiddenRoomsCount == 1)
        
        chatGifs.showHiddenRooms()
        #expect(chatGifs.hiddenRoomsCount == 0)
        #expect(chatGifs.entries.isEmpty)
        chatGifs.didShow([entry("c", roomID: "!work:gua.test"), entry("b")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["c"])
    }
    
    @Test
    func aChatHiddenWhileItsMessagesAreReadIsLeftOut() async {
        chatGifs.didShow([entry("a", roomID: "!work:gua.test"), entry("b")], in: chat)
        clientProxy.readChatGifClosure = { [weak self] entry in
            self?.chatGifs.hideRoom(id: "!work:gua.test")
            return self?.reading(of: entry) ?? .unavailable
        }
        
        #expect(await page().gifs.map(\.entry.eventID) == ["b"])
    }
    
    @Test
    func clearingHoldsWhileTheSameGifsStayOnScreen() {
        chatGifs.didShow([entry("a"), entry("b")], in: chat)
        chatGifs.clear()
        #expect(chatGifs.entries.isEmpty)
        
        chatGifs.didShow([entry("c"), entry("a"), entry("b")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["c"])
        
        // Something covers the older ones for a while.
        chatGifs.didShow([entry("c")], in: chat)
        chatGifs.didShow([], in: chat)
        chatGifs.didShow([entry("c"), entry("a"), entry("b")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["c"])
        
        chatGifs.didScroll(to: [entry("c"), entry("b")], in: chat)
        chatGifs.didShow([entry("c"), entry("a"), entry("b")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["a", "c"])
    }
    
    @Test
    func eachOpenTimelineHasItsOwnScreen() {
        let thread = NSObject()
        chatGifs.didShow([entry("a")], in: chat)
        chatGifs.didShow([entry("b")], in: thread)
        chatGifs.clear()
        
        chatGifs.didScroll(to: [], in: thread)
        chatGifs.didShow([entry("a")], in: chat)
        #expect(chatGifs.entries.isEmpty)
        chatGifs.didShow([entry("b")], in: thread)
        #expect(chatGifs.entries.map(\.eventID) == ["b"])
        
        // The chat is left and opened again.
        chat = NSObject()
        chatGifs.didShow([entry("a")], in: chat)
        #expect(chatGifs.entries.map(\.eventID) == ["a", "b"])
    }
    
    @Test
    func whatIsOnScreenCountsAgainOnceItsHiddenChatIsShown() {
        let otherChat = NSObject()
        chatGifs.didShow([entry("a")], in: chat)
        chatGifs.didShow([entry("b", roomID: "!work:gua.test")], in: otherChat)
        chatGifs.clear()
        
        chatGifs.hideRoom(id: "!family:gua.test")
        chatGifs.showHiddenRooms()
        chatGifs.didShow([entry("a")], in: chat)
        chatGifs.didShow([entry("b", roomID: "!work:gua.test")], in: otherChat)
        
        #expect(chatGifs.entries.map(\.eventID) == ["a"])
    }
    
    @Test
    func theSamePictureIsShownOnce() async {
        chatGifs.didShow([entry("new"), entry("forwarded"), entry("uploaded"), entry("other")], in: chat)
        readings = ["new": .gif(gif("new", address: "one")),
                    "forwarded": .gif(gif("forwarded", address: "one", fileSize: nil)),
                    "uploaded": .gif(gif("uploaded", address: "two")),
                    "other": .gif(gif("other", address: "three", fileSize: 1001))]
        
        #expect(await page().gifs.map(\.entry.eventID) == ["new", "other"])
        #expect(chatGifs.entries.count == 4)
    }
    
    @Test
    func aPageGoesOnUntilItIsFull() async {
        for index in (0..<100).reversed() {
            chatGifs.didShow([entry("\(index)")], in: chat)
            if index < 40 {
                readings["\(index)"] = .gone
            }
        }
        
        let first = await page()
        #expect(first.gifs.map(\.entry.eventID) == (40..<90).map(String.init))
        #expect(first.rest.count == 10)
        #expect(chatGifs.entries.count == 60)
        
        let second = await chatGifs.page(of: first.rest, after: first.gifs)
        #expect(second.gifs.map(\.entry.eventID) == (90..<100).map(String.init))
        #expect(second.rest.isEmpty)
    }
    
    @Test
    func nothingIsRememberedWithoutAProvider() {
        gifProviders.send([])
        chatGifs.didShow([entry("a")], in: chat)
        #expect(chatGifs.entries.isEmpty)
        
        gifProviders.send([GifProviderMock()])
        chatGifs.didShow([entry("a")], in: chat)
        #expect(chatGifs.entries.count == 1)
    }
    
    @Test
    func signingOutTakesTheListAway() throws {
        chatGifs.didShow([entry("a")], in: chat)
        chatGifs.hideRoom(id: "!work:gua.test")
        SessionFile(url: directories.dataDirectory).waitForWrites()
        
        try directories.delete()
        chatGifs.didShow([entry("b")], in: chat)
        SessionFile(url: directories.dataDirectory).waitForWrites()
        
        #expect(!FileManager.default.fileExists(atPath: directories.dataDirectory.path(percentEncoded: false)))
        chatGifs = makeChatGifs()
        #expect(chatGifs.entries.isEmpty)
        #expect(chatGifs.hiddenRoomsCount == 0)
    }
    
    private func makeChatGifs() -> ChatGifs {
        ChatGifs(directory: directories.dataDirectory, clientProxy: clientProxy, gifProviders: gifProvidersMock)
    }
    
    private func page() async -> ChatGifs.Page {
        await chatGifs.page(of: chatGifs.entries, after: [])
    }
    
    private func reading(of entry: ChatGifEntry) -> ChatGifReading {
        readings[entry.eventID] ?? .gif(gif(entry.eventID, address: entry.eventID, fileSize: nil))
    }
    
    private func entry(_ eventID: String, roomID: String = "!family:gua.test", width: Int? = nil, height: Int? = nil) -> ChatGifEntry {
        ChatGifEntry(roomID: roomID, eventID: eventID, lastSeen: .mock, width: width, height: height)
    }
    
    private func gif(_ eventID: String, address: String, fileSize: UInt? = 1000) -> ChatGif {
        guard let url = URL(string: "mxc://gua.test/\(address)"), let source = try? MediaSourceProxy(url: url, mimeType: "image/gif") else {
            fatalError("Invalid address")
        }
        return ChatGif(entry: entry(eventID),
                       roomName: "Family",
                       imageInfo: ImageInfoProxy(source: source, width: 200, height: 100, mimeType: "image/gif", fileSize: fileSize))
    }
}
