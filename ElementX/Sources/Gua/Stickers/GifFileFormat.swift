//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// What a downloaded file is by its first bytes, whatever its name or the provider say.
nonisolated enum GifFileFormat {
    case animatedWebP
    case gif
    case jpeg
    
    var mimeType: String {
        switch self {
        case .animatedWebP: "image/webp"
        case .gif: "image/gif"
        case .jpeg: "image/jpeg"
        }
    }
    
    var fileExtension: String {
        switch self {
        case .animatedWebP: "webp"
        case .gif: "gif"
        case .jpeg: "jpg"
        }
    }
    
    init?(data: Data) {
        let bytes = [UInt8](data.prefix(21))
        if bytes.starts(with: "GIF87a".utf8) || bytes.starts(with: "GIF89a".utf8) {
            self = .gif
        } else if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            self = .jpeg
        } else if bytes.count == 21, bytes.starts(with: "RIFF".utf8), bytes[8..<16].elementsEqual("WEBPVP8X".utf8), bytes[20] & 0b10 != 0 {
            // Only the extended format can hold an animation, and the flag says that it does.
            self = .animatedWebP
        } else {
            return nil
        }
    }
}
