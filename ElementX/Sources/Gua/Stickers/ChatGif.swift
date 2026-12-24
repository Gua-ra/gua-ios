//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation
import MatrixRustSDK

/// Where a GIF was seen, and nothing about the GIF but its shape.
nonisolated struct ChatGifEntry: Codable, Hashable, Identifiable {
    let roomID: String
    let eventID: String
    let lastSeen: Date
    let width: Int?
    let height: Int?
    
    var id: String {
        "\(roomID)|\(eventID)"
    }
}

extension ChatGifEntry {
    /// `nil` for anything but a GIF, and for one that is still being sent.
    init?(item: RoomTimelineItemType, roomID: String) {
        guard case .image(let item) = item, item.content.imageInfo.isGif, let eventID = item.id.eventID else { return nil }
        let size = item.content.imageInfo.size
        self.init(roomID: roomID, eventID: eventID, lastSeen: .now, width: size.map { Int($0.width) }, height: size.map { Int($0.height) })
    }
}

/// A GIF as its message describes it now.
nonisolated struct ChatGif: Hashable, Identifiable {
    enum Picture: Hashable {
        case address(URL?)
        case file(size: UInt, width: Int?, height: Int?, mimeType: String?)
    }
    
    let entry: ChatGifEntry
    let roomName: String?
    let imageInfo: ImageInfoProxy
    
    var id: String {
        entry.id
    }
    
    /// The sender's app wrote the size, so it can be anything.
    var tileAspectRatio: CGFloat {
        min(max(aspectRatio ?? 1, 0.4), 2.5)
    }
    
    /// Without it the picture keeps its own shape.
    var aspectRatio: CGFloat? {
        guard let width = entry.width, let height = entry.height, width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }
    
    /// Two GIFs with one of these in common are the same picture. A new upload has a new address, and a new key and hash
    /// in an encrypted chat, so the size in bytes and the shape have to tell.
    var pictures: Set<Picture> {
        var pictures: Set<Picture> = [.address(imageInfo.source.url)]
        if let fileSize = imageInfo.fileSize, fileSize > 0 {
            pictures.insert(.file(size: fileSize, width: entry.width, height: entry.height, mimeType: imageInfo.mimeType))
        }
        return pictures
    }
}

/// What reading the message of a remembered GIF again came to.
enum ChatGifReading {
    case gif(ChatGif)
    /// Deleted, unreadable, no longer a GIF, or in a chat the user is not in any more.
    case gone
    /// The media previews setting hides the media of its chat, or the user ignores its sender.
    case hidden
    /// It could not be read now, which says nothing about the message.
    case unavailable
}

extension ClientProtocol {
    /// Reads the message without opening its chat. Nothing here is logged, not even a failure, as its ids say where the user saw what.
    func readChatGif(_ entry: ChatGifEntry, mediaVisibility: TimelineMediaVisibility, ignoredUsers: [String], knowsAllRooms: Bool) async -> ChatGifReading {
        guard let room = try? getRoom(roomId: entry.roomID) else { return knowsAllRooms ? .gone : .unavailable }
        guard room.membership() == .joined else { return .gone }
        guard await !mediaVisibility.hidesMedia(in: room) else { return .hidden }
        
        let event: TimelineEvent
        do {
            event = try await room.loadOrFetchEvent(eventId: entry.eventID)
        } catch ClientError.MatrixApi(.notFound, _, _, _), ClientError.MatrixApi(.forbidden, _, _, _) {
            return .gone
        } catch {
            return .unavailable
        }
        
        guard !ignoredUsers.contains(event.senderId()) else { return .hidden }
        
        // The SDK throws for the content of a deleted message.
        guard case .messageLike(content: .roomMessage(messageType: .image(let image), _)) = try? event.content() else { return .gone }
        let imageInfo = ImageInfoProxy(source: image.source,
                                       width: image.info?.width,
                                       height: image.info?.height,
                                       mimeType: image.info?.mimetype,
                                       fileSize: image.info?.size.map(UInt.init),
                                       isAnimated: image.info?.isAnimated ?? false)
        guard imageInfo.isGif else { return .gone }
        return .gif(ChatGif(entry: entry, roomName: room.displayName(), imageInfo: imageInfo))
    }
}

private extension ImageInfoProxy {
    var isGif: Bool {
        isAnimated || mimeType == "image/gif"
    }
}

private extension TimelineMediaVisibility {
    /// An unknown join rule counts as public, as in the timeline.
    func hidesMedia(in room: Room) async -> Bool {
        switch self {
        case .always:
            return false
        case .privateOnly:
            guard let roomInfo = try? await room.roomInfo() else { return true }
            return !(RoomInfoProxy(roomInfo: roomInfo).isPrivate ?? false)
        case .never:
            return true
        }
    }
}
