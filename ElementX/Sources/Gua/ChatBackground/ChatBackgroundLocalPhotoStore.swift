//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct ChatBackgroundLocalPhoto: Codable, Hashable {
    /// Unique per photo, so URL-keyed caches never show an earlier one.
    let fileName: String
    let width: Int
    let height: Int
    let size: Int
    let blurhash: String?
    let dim: Double
    let alignX: Double
    let alignY: Double
    /// The account data's wallpaper identity when the photo was set; any other means a newer default.
    let basis: String
    
    enum CodingKeys: String, CodingKey {
        case fileName = "file"
        case width = "w"
        case height = "h"
        case size
        case blurhash
        case dim
        case alignX = "align_x"
        case alignY = "align_y"
        case basis
    }
}

nonisolated enum ChatBackgroundLocalPhotoError: Error {
    case failedStoring
}

nonisolated struct ChatBackgroundLocalPhotoStore: Sendable {
    private let directory: URL
    /// Serialises saves off the main actor with deletions on it.
    private let queue = DispatchQueue(label: "global.gua.chat-theme-default-photo")
    
    private var recordURL: URL {
        directory.appending(path: "photo.json")
    }
    
    init(sessionDataDirectory: URL) {
        directory = sessionDataDirectory.appending(path: "chat-theme-default-photo")
    }
    
    func load() -> ChatBackgroundLocalPhoto? {
        queue.sync {
            guard let photo = record(), FileManager.default.fileExists(atPath: fileURL(for: photo).path(percentEncoded: false)) else {
                return nil
            }
            return photo
        }
    }
    
    func save(jpeg data: Data,
              width: Int,
              height: Int,
              blurhash: String?,
              dim: Double,
              alignX: Double,
              alignY: Double,
              basis: String) throws -> ChatBackgroundLocalPhoto {
        try queue.sync {
            // A save that lands after sign-out must not recreate the session's directory.
            if !FileManager.default.directoryExists(at: directory) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            
            let photo = ChatBackgroundLocalPhoto(fileName: "\(UUID().uuidString).jpg",
                                                 width: width,
                                                 height: height,
                                                 size: data.count,
                                                 blurhash: blurhash,
                                                 dim: dim,
                                                 alignX: alignX,
                                                 alignY: alignY,
                                                 basis: basis)
            try data.write(to: fileURL(for: photo), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try JSONEncoder().encode(photo).write(to: recordURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "jpg" && file.lastPathComponent != photo.fileName {
                try? FileManager.default.removeItem(at: file)
            }
            return photo
        }
    }
    
    func delete(_ photo: ChatBackgroundLocalPhoto) {
        queue.sync {
            do {
                let url = fileURL(for: photo)
                if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: url)
                }
                if record()?.fileName == photo.fileName {
                    try FileManager.default.removeItem(at: recordURL)
                }
            } catch {
                MXLog.error("Failed deleting the default chat photo: \(error)")
            }
        }
    }
    
    func fileURL(for photo: ChatBackgroundLocalPhoto) -> URL {
        directory.appending(path: photo.fileName)
    }
    
    /// A file URL must never reach room state or account data.
    func wallpaper(for photo: ChatBackgroundLocalPhoto) -> ChatBackground {
        .photo(ChatBackground.Photo(url: fileURL(for: photo).absoluteString,
                                    mimetype: ChatBackgroundPhotoUpload.mimetype,
                                    width: photo.width,
                                    height: photo.height,
                                    size: photo.size,
                                    blurhash: photo.blurhash,
                                    dim: photo.dim,
                                    alignX: photo.alignX,
                                    alignY: photo.alignY))
    }
    
    private func record() -> ChatBackgroundLocalPhoto? {
        guard let data = try? Data(contentsOf: recordURL) else { return nil }
        return try? JSONDecoder().decode(ChatBackgroundLocalPhoto.self, from: data)
    }
}
