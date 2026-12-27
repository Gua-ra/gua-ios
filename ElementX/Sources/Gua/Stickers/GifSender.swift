//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import MatrixRustSDK
import SwiftUI

enum GifSenderError: Error {
    case noRendition
    case downloadFailed(GifProviderError)
    case invalidImage
    case sendFailed(TimelineControllerError)
}

// sourcery: AutoMockable
protocol GifSenderProtocol {
    /// Sends the provider's file as is through the send queue, so it gets a local echo, retry and encrypted media.
    func send(_ item: GifItem, from provider: GifProvider, caption: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError>
    /// Sends the file as a new one, so that the message says nothing about the chat it comes from.
    func send(_ gif: ChatGif, through mediaProvider: MediaProviderProtocol, caption: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError>
}

final class GifSender: GifSenderProtocol {
    nonisolated static let maxDownloadSize = 10_000_000
    
    private let timelineController: TimelineControllerProtocol
    private let temporaryDirectory: URL
    
    init(timelineController: TimelineControllerProtocol, temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.timelineController = timelineController
        self.temporaryDirectory = temporaryDirectory
    }
    
    func send(_ item: GifItem, from provider: GifProvider, caption: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError> {
        guard let choice = item.sendChoice else { return .failure(.noRendition) }
        
        async let animatedDownload = provider.data(from: choice.animated.url)
        async let stillDownload = provider.data(from: choice.still.url)
        let animatedData: Data
        let stillData: Data?
        switch await (animatedDownload, stillDownload) {
        case (.success(let animated), .success(let still)):
            (animatedData, stillData) = (animated, GifFileFormat(data: still) == .jpeg ? still : nil)
        case (.success(let animated), .failure(let error)) where error.isMissingFile:
            (animatedData, stillData) = (animated, nil)
        case (.failure(let error), _), (_, .failure(let error)):
            return .failure(.downloadFailed(error))
        }
        return await send(animatedData,
                          still: stillData,
                          body: choice.body,
                          text: Self.text(caption: caption, credit: choice.creditedBody),
                          inReplyToEventID: inReplyToEventID)
    }
    
    func send(_ gif: ChatGif, through mediaProvider: MediaProviderProtocol, caption: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError> {
        // What the message says of the size is only a reason not to download it.
        guard gif.imageInfo.fileSize ?? 0 <= Self.maxDownloadSize else { return .failure(.downloadFailed(.tooLarge)) }
        guard case .success(let data) = await mediaProvider.loadImageDataFromSource(gif.imageInfo.source) else {
            return .failure(.downloadFailed(.unavailable))
        }
        return await send(data, still: nil, body: GifSendChoice.defaultBody, text: caption, inReplyToEventID: inReplyToEventID)
    }
    
    /// Without a still, the first frame is the still.
    private func send(_ animatedData: Data, still stillData: Data?, body: String, text: String?, inReplyToEventID: String?) async -> Result<Void, GifSenderError> {
        guard let animated = DownloadedImage(data: animatedData, formats: [.animatedWebP, .gif]),
              let stillData = stillData ?? Self.firstFrame(of: animatedData),
              let still = DownloadedImage(data: stillData, formats: [.jpeg]) else {
            return .failure(.invalidImage)
        }
        
        let folder = temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let imageURL = folder.appending(path: Self.filename(for: body, format: animated.format))
        let thumbnailURL = folder.appending(path: "thumbnail.jpg")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try animatedData.write(to: imageURL)
            try stillData.write(to: thumbnailURL)
        } catch {
            MXLog.error("Failed writing the GIF to send: \(error)")
            return .failure(.invalidImage)
        }
        
        let imageInfo = ImageInfo(height: UInt64(animated.height),
                                  width: UInt64(animated.width),
                                  mimetype: animated.format.mimeType,
                                  size: UInt64(animatedData.count),
                                  thumbnailInfo: ThumbnailInfo(height: UInt64(still.height),
                                                               width: UInt64(still.width),
                                                               mimetype: still.format.mimeType,
                                                               size: UInt64(stillData.count)),
                                  thumbnailSource: nil,
                                  blurhash: UIImage(data: stillData)?.blurHash(numberOfComponents: (3, 3)),
                                  isAnimated: true)
        
        return await timelineController.sendAnimatedImage(url: imageURL,
                                                          thumbnailURL: thumbnailURL,
                                                          imageInfo: imageInfo,
                                                          caption: text,
                                                          inReplyToEventID: inReplyToEventID)
            .mapError(GifSenderError.sendFailed)
    }
    
    nonisolated static func firstFrame(of animated: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(animated as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return UIImage(cgImage: frame).jpegData(compressionQuality: 0.8)
    }
    
    /// The credit a licence asks for goes out as visible text, below what the user wrote.
    static func text(caption: String?, credit: String?) -> String? {
        let lines = [caption, credit].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
    
    /// Web clients show an image whose name has no extension as a file to download.
    static func filename(for title: String, format: GifFileFormat) -> String {
        let separators = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.whitespacesAndNewlines)
        let words = title.components(separatedBy: separators).filter { !$0.isEmpty }
        let name = words.joined(separator: " ").prefix(100).trimmingCharacters(in: .whitespaces)
        return "\(name.isEmpty || name.hasPrefix(".") ? GifSendChoice.defaultBody : name).\(format.fileExtension)"
    }
}

private extension GifProviderError {
    /// A refused host or an oversized file is a reason to send nothing, a file that did not arrive is not.
    var isMissingFile: Bool {
        switch self {
        case .unavailable, .network, .server: true
        case .cancelled, .disallowedURL, .tooLarge, .decoding: false
        }
    }
}

private nonisolated struct DownloadedImage {
    let width: Int
    let height: Int
    let format: GifFileFormat
    
    init?(data: Data, formats: [GifFileFormat]) {
        guard data.count <= GifSender.maxDownloadSize,
              let format = GifFileFormat(data: data), formats.contains(format),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        self.width = width
        self.height = height
        self.format = format
    }
}
