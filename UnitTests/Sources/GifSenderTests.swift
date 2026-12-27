//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Foundation
import ImageIO
import MatrixRustSDK
import Testing
import UniformTypeIdentifiers

@MainActor
final class GifSenderTests {
    /// A 1×1 lossless WebP.
    static let stillWebP = Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==") ?? Data()
    /// The same picture as two frames of 100 ms.
    static let webp = Data(base64Encoded: "UklGRoAAAABXRUJQVlA4WAoAAAASAAAAAAAAAAAAQU5JTQYAAAAAAAAAAABBTk1GJgAAAAAAAAAAAAAAAAAAAGQAAABWUDhMDQAAAC8AAAAQBxAREYiI/gcAQU5NRiYAAAAAAAAAAAAAAAAAAABkAAAAVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==") ?? Data()
    
    private let item = GifItem(id: "hello-42",
                               title: "Hello",
                               renditions: [.hd: GifRendition(name: .hd,
                                                              animated: GifFile(url: "https://static.klipy.com/hd.webp", width: 498, height: 280, size: 2_000_000),
                                                              still: GifFile(url: "https://static.klipy.com/hd.jpg", width: 498, height: 280, size: 16000)),
                                            .md: GifRendition(name: .md,
                                                              animated: GifFile(url: "https://static.klipy.com/md.webp", width: 320, height: 180, size: 300_000),
                                                              still: GifFile(url: "https://static.klipy.com/md.jpg", width: 320, height: 180, size: 9000))])
    
    private var provider: GifProviderMock!
    private var timelineController: TimelineControllerMock!
    private var sender: GifSender!
    private var sent: SentImage?
    
    init() throws {
        let jpeg = try Self.jpeg(width: 4, height: 3)
        provider = GifProviderMock()
        provider.dataFromClosure = { url in
            switch url.pathExtension {
            case "webp": .success(Self.webp)
            case "jpg": .success(jpeg)
            default: .failure(.disallowedURL)
            }
        }
        timelineController = TimelineControllerMock()
        timelineController.sendAnimatedImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDClosure = { [weak self] url, _, imageInfo, caption, inReplyToEventID in
            if let image = try? Data(contentsOf: url) {
                self?.sent = SentImage(url: url, image: image, imageInfo: imageInfo, caption: caption, inReplyToEventID: inReplyToEventID)
            }
            return .success(())
        }
        sender = GifSender(timelineController: timelineController)
    }
    
    @Test
    func sendsTheProvidersFileAsAnAnimatedImageThroughTheSendQueue() async throws {
        try await sender.send(item, from: provider, caption: "So true", inReplyToEventID: "$reply").get()
        
        #expect(provider.dataFromReceivedInvocations.map(\.absoluteString).sorted() == ["https://static.klipy.com/md.jpg", "https://static.klipy.com/md.webp"])
        let sent = try #require(sent)
        #expect(sent.caption == "So true")
        #expect(sent.inReplyToEventID == "$reply")
        #expect(sent.url.lastPathComponent == "Hello.webp")
        #expect(sent.image == Self.webp)
        #expect(sent.imageInfo.isAnimated == true)
        #expect(sent.imageInfo.mimetype == "image/webp")
        #expect(sent.imageInfo.width == 1)
        #expect(sent.imageInfo.height == 1)
        #expect(sent.imageInfo.size == UInt64(Self.webp.count))
        #expect(sent.imageInfo.thumbnailInfo?.mimetype == "image/jpeg")
        #expect(sent.imageInfo.thumbnailInfo?.width == 4)
        #expect(sent.imageInfo.thumbnailInfo?.height == 3)
        #expect(sent.imageInfo.blurhash != nil)
        #expect(!FileManager.default.fileExists(atPath: sent.url.deletingLastPathComponent().path(percentEncoded: false)))
    }
    
    @Test
    func failedDownloadSendsNothing() async {
        provider.dataFromClosure = { _ in .failure(.network(URLError(.notConnectedToInternet))) }
        
        guard case .failure(.downloadFailed) = await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected the download to fail")
            return
        }
        #expect(!timelineController.sendAnimatedImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func aStillThatDoesNotArriveIsMadeFromTheGIF() async throws {
        let gif = try Self.image(.gif, width: 4, height: 3)
        provider.dataFromClosure = { $0.pathExtension == "webp" ? .success(gif) : .failure(.server(status: 404)) }
        
        try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
        
        #expect(sent?.imageInfo.thumbnailInfo?.mimetype == "image/jpeg")
        #expect(sent?.imageInfo.thumbnailInfo?.width == 4)
    }
    
    @Test
    func aStillInAnotherFormatIsMadeFromTheGIF() async throws {
        let gif = try Self.image(.gif, width: 4, height: 3)
        for still in try [Self.image(.png, width: 8, height: 6), Self.webp, Data("<html></html>".utf8), Data()] {
            serve(animated: gif, still: still)
            
            try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
            
            #expect(sent?.imageInfo.thumbnailInfo?.mimetype == "image/jpeg")
            #expect(sent?.imageInfo.thumbnailInfo?.width == 4)
        }
    }
    
    @Test
    func aStillThatIsRefusedStopsTheSend() async {
        for error in [GifProviderError.disallowedURL, .tooLarge] {
            provider.dataFromClosure = { $0.pathExtension == "webp" ? .success(Self.webp) : .failure(error) }
            guard case .failure(.downloadFailed) = await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil) else {
                Issue.record("Expected \(error) to stop the send")
                return
            }
        }
        #expect(!timelineController.sendAnimatedImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func itemWithoutARenditionIsRefused() async {
        guard case .failure(.noRendition) = await sender.send(GifItem(id: "x", title: "", renditions: [:]), from: provider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected no rendition")
            return
        }
        #expect(!provider.dataFromCalled)
    }
    
    @Test
    func theCreditALicenceAsksForIsVisibleInTheMessage() async throws {
        var item = item
        item.credit = GifCredit(author: "Example Studio", licence: "CC-BY-4.0")
        
        try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
        #expect(sent?.caption == "Hello (Example Studio, CC-BY-4.0)")
        
        try await sender.send(item, from: provider, caption: "So true", inReplyToEventID: nil).get()
        #expect(sent?.caption == "So true\nHello (Example Studio, CC-BY-4.0)")
    }
    
    @Test
    func withoutACaptionOrACreditThereIsNoCaption() async throws {
        try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
        
        #expect(try #require(sent).caption == nil)
        #expect(sent?.url.lastPathComponent == "Hello.webp")
    }
    
    @Test
    func aGIFFileIsSentAsOne() async throws {
        let gif = try Self.image(.gif, width: 4, height: 3)
        try serve(animated: gif, still: Self.jpeg(width: 4, height: 3))
        
        try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
        
        #expect(sent?.image == gif)
        #expect(sent?.imageInfo.mimetype == "image/gif")
        // The provider's address ends in .webp, which says nothing about the file.
        #expect(sent?.url.lastPathComponent == "Hello.gif")
    }
    
    @Test
    func filesThatAreNotWhatTheProviderSaysAreRefused() async throws {
        let jpeg = try Self.jpeg(width: 4, height: 3)
        let png = try Self.image(.png, width: 4, height: 3)
        let html = Data("<html></html>".utf8)
        
        for (animated, still) in [(Self.stillWebP, jpeg), (jpeg, jpeg), (png, jpeg), (html, jpeg), (Data(), jpeg)] {
            serve(animated: animated, still: still)
            guard case .failure(.invalidImage) = await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil) else {
                Issue.record("Expected \(animated) and \(still) to be refused")
                return
            }
        }
        #expect(!timelineController.sendAnimatedImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func filesOverTenMegabytesAreRefused() async throws {
        let jpeg = try Self.jpeg(width: 4, height: 3)
        // Bytes after the end of a WebP or a JPEG are ignored, so both still open as images.
        let padding = Data(count: GifSender.maxDownloadSize)
        serve(animated: Self.webp + padding, still: jpeg)
        guard case .failure(.invalidImage) = await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected the GIF to be refused")
            return
        }
        
        serve(animated: Self.webp, still: jpeg + padding)
        guard case .failure(.invalidImage) = await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected the still to be refused")
            return
        }
        
        serve(animated: Self.webp + padding.dropLast(Self.webp.count), still: jpeg)
        try await sender.send(item, from: provider, caption: nil, inReplyToEventID: nil).get()
        #expect(sent?.image.count == GifSender.maxDownloadSize)
    }
    
    @Test
    func aGifFromAChatIsSentAsANewFile() async throws {
        let gif = try Self.image(.gif, width: 4, height: 3)
        let mediaProvider = MediaProviderMock(.init())
        mediaProvider.loadImageDataFromSourceClosure = { _ in .success(gif) }
        
        // The send queue encrypts the file for the chat it goes to, so all it may get is the file.
        for isEncrypted in [true, false] {
            let chatGif = try chatGif(isEncrypted: isEncrypted)
            try await sender.send(chatGif, through: mediaProvider, caption: nil, inReplyToEventID: "$reply").get()
            
            #expect(mediaProvider.loadImageDataFromSourceReceivedSource == chatGif.imageInfo.source)
            let sent = try #require(sent)
            #expect(sent.image == gif)
            #expect(sent.url.isFileURL)
            #expect(sent.url.lastPathComponent == "GIF.gif")
            #expect(sent.caption == nil)
            #expect(sent.inReplyToEventID == "$reply")
            #expect(sent.imageInfo.isAnimated == true)
            #expect(sent.imageInfo.mimetype == "image/gif")
            #expect(sent.imageInfo.width == 4)
            #expect(sent.imageInfo.height == 3)
            #expect(sent.imageInfo.thumbnailInfo?.mimetype == "image/jpeg")
            #expect(sent.imageInfo.thumbnailSource == nil)
        }
        
        try await sender.send(chatGif(), through: mediaProvider, caption: "So true", inReplyToEventID: nil).get()
        #expect(sent?.caption == "So true")
        #expect(sent?.url.lastPathComponent == "GIF.gif")
        
        mediaProvider.loadImageDataFromSourceClosure = { _ in .success(Self.webp) }
        try await sender.send(chatGif(), through: mediaProvider, caption: nil, inReplyToEventID: nil).get()
        #expect(sent?.url.lastPathComponent == "GIF.webp")
        #expect(!provider.dataFromCalled)
    }
    
    @Test
    func aGifFromAChatPassesTheSameChecks() async throws {
        let mediaProvider = MediaProviderMock(.init())
        let gif = try Self.image(.gif, width: 4, height: 3)
        for file in try [Self.stillWebP, Self.jpeg(width: 4, height: 3), Data("<html></html>".utf8), gif + Data(count: GifSender.maxDownloadSize)] {
            mediaProvider.loadImageDataFromSourceClosure = { _ in .success(file) }
            guard case .failure(.invalidImage) = try await sender.send(chatGif(), through: mediaProvider, caption: nil, inReplyToEventID: nil) else {
                Issue.record("Expected \(file) to be refused")
                return
            }
        }
        
        mediaProvider.loadImageDataFromSourceClosure = { _ in .failure(.failedRetrievingImage) }
        guard case .failure(.downloadFailed(.unavailable)) = try await sender.send(chatGif(), through: mediaProvider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected the download to fail")
            return
        }
        
        let loads = mediaProvider.loadImageDataFromSourceCallsCount
        guard case .failure(.downloadFailed(.tooLarge)) = try await sender.send(chatGif(fileSize: UInt(GifSender.maxDownloadSize) + 1), through: mediaProvider, caption: nil, inReplyToEventID: nil) else {
            Issue.record("Expected the GIF to be too large")
            return
        }
        #expect(mediaProvider.loadImageDataFromSourceCallsCount == loads)
        #expect(!timelineController.sendAnimatedImageUrlThumbnailURLImageInfoCaptionInReplyToEventIDCalled)
    }
    
    @Test
    func filenameIsTheTitleMadeSafeWithTheExtensionOfTheFile() {
        #expect(GifSender.filename(for: "Hello", format: .animatedWebP) == "Hello.webp")
        #expect(GifSender.filename(for: "Hello", format: .gif) == "Hello.gif")
        #expect(GifSender.filename(for: "Good morning: the sun rises", format: .animatedWebP) == "Good morning the sun rises.webp")
        #expect(GifSender.filename(for: " Yes/No:  a\nb \\ c ", format: .animatedWebP) == "Yes No a b c.webp")
        #expect(GifSender.filename(for: "  ", format: .animatedWebP) == "GIF.webp")
        #expect(GifSender.filename(for: "../etc", format: .gif) == "GIF.gif")
        #expect(GifSender.filename(for: String(repeating: "a", count: 300), format: .gif) == String(repeating: "a", count: 100) + ".gif")
    }
    
    @Test
    func theNameShownInTheAppHasNoExtension() throws {
        let gif = try Self.content("Happy Birthday.webp")
        #expect(gif.displayName == "Happy Birthday")
        #expect(gif.filename == "Happy Birthday.webp")
        #expect(try Self.content("GIF.GIF").displayName == "GIF")
        #expect(try Self.content("cat.gif", isAnimated: false, contentType: .gif).displayName == "cat")
        #expect(try Self.content("Hello").displayName == "Hello")
        #expect(try Self.content(".gif").displayName == ".gif")
        // A photo keeps its name.
        #expect(try Self.content("photo.webp", isAnimated: false, contentType: .webP).displayName == "photo.webp")
        
        let id = TimelineItemIdentifier.randomEvent
        #expect(GalleryItem.image(id: GalleryItemID(timelineItemID: id, mediaIndex: 0), gif).displayName == "Happy Birthday")
        
        let sender = TimelineItemSender(id: "@bob:example.org")
        let item = ImageRoomTimelineItem(id: id, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true, sender: sender, content: gif)
        #expect(item.body == "Happy Birthday")
        
        let result = SearchServiceResult(roomID: "!room:example.org", eventID: "$event", sender: sender, content: .message(.image(gif)), timestamp: .mock)
        #expect(SearchScreenMessage(result, roomSummary: nil, isOutgoing: false).mediaPreview?.title == "Happy Birthday")
    }
    
    private static func content(_ filename: String, isAnimated: Bool = true, contentType: UTType? = nil) throws -> ImageRoomTimelineItemContent {
        try ImageRoomTimelineItemContent(filename: filename,
                                         imageInfo: ImageInfoProxy(source: MediaSourceProxy(url: "mxc://example.org/gif", mimeType: nil), width: nil, height: nil, mimeType: nil, fileSize: nil, isAnimated: isAnimated),
                                         thumbnailInfo: nil,
                                         contentType: contentType)
    }
    
    private func chatGif(isEncrypted: Bool = false, fileSize: UInt = 1000) throws -> ChatGif {
        let url = "mxc://gua.test/original"
        let key = #"{"kty":"oct","key_ops":["encrypt","decrypt"],"alg":"A256CTR","k":"aWF6-32KGYaC3A_FEUCk1Bt0JA37zP0wrStgmdCaW-0","ext":true}"#
        let file = #"{"url":"\#(url)","key":\#(key),"iv":"w+sE15fzSc0AAAAAAAAAAA","hashes":{"sha256":"fdSLu/YkRx3Wyh3KQabP3rd6+SFiKg5lsJZQHtkSAYA"},"v":"v2"}"#
        let source = isEncrypted ? try MediaSource.fromJson(json: #"{"file":\#(file)}"#) : try MediaSource.fromUrl(url: url)
        return ChatGif(entry: ChatGifEntry(roomID: "!family:gua.test", eventID: "$original", lastSeen: .mock, width: 4, height: 3),
                       roomName: "Family",
                       imageInfo: ImageInfoProxy(source: source, width: 4, height: 3, mimeType: "image/gif", fileSize: fileSize, isAnimated: true))
    }
    
    private func serve(animated: Data, still: Data) {
        provider.dataFromClosure = { .success($0.pathExtension == "webp" ? animated : still) }
    }
    
    private static func jpeg(width: Int, height: Int) throws -> Data {
        try image(.jpeg, width: width, height: height)
    }
    
    private static func image(_ type: UTType, width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

private struct SentImage {
    let url: URL
    let image: Data
    let imageInfo: ImageInfo
    let caption: String?
    let inReplyToEventID: String?
}
