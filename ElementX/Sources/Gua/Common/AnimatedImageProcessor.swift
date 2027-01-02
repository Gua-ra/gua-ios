//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import ImageIO
import Kingfisher
import SwiftUI

/// Supports animated WebP and APNG. Kingfisher's default processor animates only GIFs and reads frame delays only from GIF metadata.
nonisolated struct AnimatedImageProcessor: ImageProcessor {
    let identifier = "global.gua.animated-image"
    
    func process(item: ImageProcessItem, options: KingfisherParsedOptionsInfo) -> KFCrossPlatformImage? {
        switch item {
        case .image(let image):
            return image
        case .data(let data):
            guard let frameSource = AnimatedImageFrameSource(data: data), frameSource.frameCount > 1 else {
                return UIImage(data: data, scale: options.scaleFactor)
            }
            let creatingOptions = ImageCreatingOptions(scale: options.scaleFactor,
                                                       preloadAll: options.preloadAllAnimationData,
                                                       onlyFirstFrame: options.onlyLoadFirstFrame)
            return KingfisherWrapper.animatedImage(source: frameSource, options: creatingOptions)
        }
    }
    
    /// `MediaProvider` caches a still image under the same URL. The processor identifier distinguishes the two entries.
    static func cachedImage(for url: URL) -> UIImage? {
        ImageCache.default.retrieveImageInMemoryCache(forKey: url.absoluteString, options: [.processor(AnimatedImageProcessor())])
    }
    
    /// Must use the same key and processor identifier as Kingfisher's own caching.
    @concurrent
    static func cache(_ data: Data, for url: URL) async {
        let processor = AnimatedImageProcessor()
        guard let image = processor.process(item: .data(data), options: KingfisherParsedOptionsInfo(nil)) else { return }
        try? await ImageCache.default.store(image, forKey: url.absoluteString, processorIdentifier: processor.identifier, toDisk: false)
    }
}

private nonisolated struct AnimatedImageFrameSource: ImageFrameSource {
    static let defaultFrameDuration = 0.1
    
    let data: Data?
    private let imageSource: CGImageSource
    
    var frameCount: Int {
        CGImageSourceGetCount(imageSource)
    }
    
    init?(data: Data) {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: true] as CFDictionary) else {
            return nil
        }
        self.data = data
        self.imageSource = imageSource
    }
    
    func frame(at index: Int, maxSize: CGSize?) -> CGImage? {
        guard let maxSize, let longEdge = scaledLongEdge(at: index, fitting: maxSize) else {
            return CGImageSourceCreateImageAtIndex(imageSource, index, nil)
        }
        // Does not apply the orientation transform because full-size frames are returned without it.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longEdge]
        return CGImageSourceCreateThumbnailAtIndex(imageSource, index, options as CFDictionary)
    }
    
    private func scaledLongEdge(at index: Int, fitting maxSize: CGSize) -> Int? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return nil
        }
        let scale = min(maxSize.width.rounded(.down) / width, maxSize.height.rounded(.down) / height)
        guard scale > 0, scale < 1 else { return nil }
        return max(1, Int((max(width, height) * scale).rounded()))
    }
    
    func duration(at index: Int) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any] else {
            return Self.defaultFrameDuration
        }
        let frameInfo = [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
                         (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
                         (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime)]
        for (dictionaryKey, unclampedKey, clampedKey) in frameInfo {
            guard let dictionary = properties[dictionaryKey] as? [CFString: Any],
                  let delay = (dictionary[unclampedKey] ?? dictionary[clampedKey]) as? Double else {
                continue
            }
            // Matches browsers, which use 100 ms for frame delays below 11 ms.
            return delay > 0.011 ? delay : Self.defaultFrameDuration
        }
        return Self.defaultFrameDuration
    }
    
    func copy() -> AnimatedImageFrameSource {
        data.flatMap(AnimatedImageFrameSource.init) ?? self
    }
}
