//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

@MainActor
struct ChatGifTests {
    private let entry = ChatGifEntry(roomID: "!family:gua.test", eventID: "$gif", lastSeen: .mock, width: 200, height: 100)
    private let client = ClientSDKMock()
    private let room = RoomSDKMock(.init(membership: .joined))
    private let event = TimelineEventSDKMock()
    
    init() throws {
        client.getRoomRoomIdReturnValue = room
        room.displayNameReturnValue = "Family"
        room.loadOrFetchEventEventIdReturnValue = event
        event.contentReturnValue = try Self.imageMessage(isAnimated: true)
        event.senderIdReturnValue = "@bob:gua.test"
    }
    
    @Test
    func aGifIsReadFromItsMessage() async throws {
        let gif = try #require(await read().gif)
        
        #expect(client.getRoomRoomIdReceivedInvocations == ["!family:gua.test"])
        #expect(room.loadOrFetchEventEventIdReceivedInvocations == ["$gif"])
        #expect(gif.entry == entry)
        #expect(gif.roomName == "Family")
        #expect(gif.imageInfo.source.url.absoluteString == "mxc://gua.test/gif")
    }
    
    @Test
    func theTypeAloneMakesItAGif() async throws {
        event.contentReturnValue = try Self.imageMessage(mimeType: "image/gif", isAnimated: nil)
        #expect(await read().gif != nil)
    }
    
    @Test
    func aDeletedMessageIsGone() async {
        event.contentThrowableError = ClientError.Generic(msg: "Redacted", details: nil)
        #expect(await read().isGone)
    }
    
    @Test
    func anUnreadableMessageIsGone() async {
        event.contentReturnValue = .messageLike(content: .roomEncrypted)
        #expect(await read().isGone)
    }
    
    @Test
    func aMessageThatIsNoLongerAnAnimatedImageIsGone() async throws {
        event.contentReturnValue = try Self.imageMessage(isAnimated: false)
        #expect(await read().isGone)
        
        event.contentReturnValue = .messageLike(content: .sticker)
        #expect(await read().isGone)
    }
    
    @Test
    func aMessageTheServerNoLongerGivesIsGone() async {
        for kind in [ErrorKind.notFound, .forbidden] {
            room.loadOrFetchEventEventIdThrowableError = ClientError.MatrixApi(kind: kind, code: "", msg: "", details: nil)
            #expect(await read().isGone)
        }
    }
    
    @Test
    func aServerThatCannotBeReachedSaysNothingAboutTheMessage() async {
        room.loadOrFetchEventEventIdThrowableError = ClientError.Generic(msg: "Offline", details: nil)
        #expect(await read().isUnavailable)
    }
    
    @Test
    func aChatTheUserLeftIsGoneWithoutReadingTheMessage() async {
        for membership in [Membership.left, .banned, .invited, .knocked] {
            room.membershipReturnValue = membership
            #expect(await read().isGone)
        }
        #expect(!room.loadOrFetchEventEventIdCalled)
    }
    
    @Test
    func aMissingChatIsGoneOnlyWhenTheChatsAreLoaded() async {
        client.getRoomRoomIdReturnValue = nil
        
        #expect(await read(knowsAllRooms: false).isUnavailable)
        #expect(await read(knowsAllRooms: true).isGone)
    }
    
    @Test
    func theMediaPreviewsSettingHidesAGifWithoutReadingTheMessage() async {
        #expect(await read(mediaVisibility: .never).isHidden)
        
        for joinRule in [MatrixRustSDK.JoinRule.public, .custom(repr: "other"), nil] {
            room.roomInfoReturnValue = Self.roomInfo(joinRule: joinRule)
            #expect(await read(mediaVisibility: .privateOnly).isHidden)
        }
        #expect(!room.loadOrFetchEventEventIdCalled)
        
        room.roomInfoReturnValue = Self.roomInfo(joinRule: .invite)
        #expect(await read(mediaVisibility: .privateOnly).gif != nil)
    }
    
    @Test
    func aGifIsHiddenWhileItsSenderIsIgnored() async {
        #expect(await read(ignoredUsers: ["@bob:gua.test"]).isHidden)
        #expect(await read(ignoredUsers: ["@ana:gua.test"]).gif != nil)
    }
    
    @Test
    func aTileStaysInProportionWhateverSizeTheSenderWrote() throws {
        let source = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/gif")), mimeType: nil)
        let ratios = [(200, 100), (1, 1_000_000), (1_000_000, 1), (0, 100), (nil, nil)].map { (width: Int?, height: Int?) in
            ChatGif(entry: ChatGifEntry(roomID: "!family:gua.test", eventID: "$gif", lastSeen: .mock, width: width, height: height),
                    roomName: nil,
                    imageInfo: ImageInfoProxy(source: source, width: nil, height: nil, mimeType: "image/gif", fileSize: nil)).tileAspectRatio
        }
        #expect(ratios == [2, 0.4, 2.5, 1, 1])
    }
    
    @Test
    func onlySentAndReceivedAnimatedImagesAreRemembered() throws {
        let source = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/gif")), mimeType: nil)
        func entry(mimeType: String, isAnimated: Bool, id: TimelineItemIdentifier.EventOrTransactionID = .eventID("$gif"), isOutgoing: Bool = false) -> ChatGifEntry? {
            let imageInfo = ImageInfoProxy(source: source, width: 200, height: 100, mimeType: mimeType, fileSize: 1000, isAnimated: isAnimated)
            let item = ImageRoomTimelineItem(id: .event(uniqueID: .init("1"), eventOrTransactionID: id),
                                             timestamp: .mock,
                                             isOutgoing: isOutgoing,
                                             isEditable: false,
                                             canBeRepliedTo: true,
                                             sender: .init(id: "@bob:gua.test"),
                                             content: .init(filename: "cat.gif", caption: "Look", imageInfo: imageInfo, thumbnailInfo: nil))
            return ChatGifEntry(item: .image(item), roomID: "!family:gua.test")
        }
        
        let received = try #require(entry(mimeType: "image/webp", isAnimated: true))
        #expect(received.roomID == "!family:gua.test")
        #expect(received.eventID == "$gif")
        #expect(received.width == 200)
        #expect(received.height == 100)
        #expect(entry(mimeType: "image/gif", isAnimated: false, isOutgoing: true) != nil)
        #expect(entry(mimeType: "image/jpeg", isAnimated: false) == nil)
        #expect(entry(mimeType: "image/gif", isAnimated: true, id: .transactionID("sending")) == nil)
        #expect(ChatGifEntry(item: .sticker(StickerRoomTimelineItem(id: .randomEvent,
                                                                    body: "Cat",
                                                                    timestamp: .mock,
                                                                    isOutgoing: false,
                                                                    isEditable: false,
                                                                    canBeRepliedTo: true,
                                                                    sender: .init(id: "@bob:gua.test"),
                                                                    imageInfo: ImageInfoProxy(source: source, width: 1, height: 1, mimeType: "image/gif", fileSize: nil, isAnimated: true),
                                                                    blurhash: nil)),
                             roomID: "!family:gua.test") == nil)
    }
    
    private func read(mediaVisibility: TimelineMediaVisibility = .always, ignoredUsers: [String] = [], knowsAllRooms: Bool = true) async -> ChatGifReading {
        await client.readChatGif(entry, mediaVisibility: mediaVisibility, ignoredUsers: ignoredUsers, knowsAllRooms: knowsAllRooms)
    }
    
    private static func imageMessage(mimeType: String = "image/webp", isAnimated: Bool?) throws -> MatrixRustSDK.TimelineEventContent {
        let info = ImageInfo(height: 100, width: 200, mimetype: mimeType, size: 1000, thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: isAnimated)
        let content = try ImageMessageContent(filename: "cat.gif", caption: "Look", formattedCaption: nil, source: .fromUrl(url: "mxc://gua.test/gif"), info: info)
        return .messageLike(content: .roomMessage(messageType: .image(content: content), inReplyToEventId: nil))
    }
    
    private static func roomInfo(joinRule: MatrixRustSDK.JoinRule?) -> RoomInfo {
        RoomInfo(id: "!family:gua.test", encryptionState: .encrypted, creators: nil, displayName: "Family", rawName: nil, topic: nil, avatarUrl: nil,
                 isDirect: false, isDm: false, isPublic: nil, isSpace: false, successorRoom: nil, isFavourite: false, isLowPriority: false,
                 canonicalAlias: nil, alternativeAliases: [], membership: .joined, inviter: nil, heroes: [], activeMembersCount: 2,
                 invitedMembersCount: 0, joinedMembersCount: 2, activeServiceMembersCount: 0, serviceMembers: [], highlightCount: 0, notificationCount: 0,
                 cachedUserDefinedNotificationMode: nil, hasRoomCall: false, activeRoomCallParticipants: [], activeRoomCallConsensusIntent: .none,
                 isMarkedUnread: false, numUnreadMessages: 0, numUnreadNotifications: 0, numUnreadMentions: 0, fullyReadEventId: nil,
                 pinnedEventIds: [], joinRule: joinRule, historyVisibility: .shared, powerLevels: nil, roomVersion: nil, privilegedCreatorsRole: false)
    }
}

private extension ChatGifReading {
    var gif: ChatGif? {
        if case .gif(let gif) = self {
            gif
        } else {
            nil
        }
    }
    
    var isGone: Bool {
        if case .gone = self {
            true
        } else {
            false
        }
    }
    
    var isHidden: Bool {
        if case .hidden = self {
            true
        } else {
            false
        }
    }
    
    var isUnavailable: Bool {
        if case .unavailable = self {
            true
        } else {
            false
        }
    }
}
