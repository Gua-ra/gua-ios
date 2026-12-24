//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension NSItemProvider {
    struct PreferredContentType {
        let type: UTType
        let fileExtension: String
    }
    
    func loadTransferable<T: Transferable>(type transferableType: T.Type) async -> T? {
        try? await withCheckedContinuation { continuation in
            _ = loadTransferable(type: T.self) { result in
                continuation.resume(returning: result)
            }
        }
        .get()
    }
    
    func loadString() async -> String? {
        try? await loadItem(forTypeIdentifier: UTType.text.identifier) as? String
    }
    
    /// Stores the item's data from the provider within the temporary directory, returning the URL on success.
    /// - Parameter withinAppGroupContainer: Whether the data needs to be shared between bundles.
    /// If passing `true` you will need to manually clean up the file once you have the data in the receiving bundle.
    func storeData(withinAppGroupContainer: Bool = false) async -> URL? {
        guard let contentType = await contentTypeToLoad() else {
            MXLog.error("Invalid NSItemProvider: \(self)")
            return nil
        }
        
        if contentType.type.identifier == UTType.image.identifier {
            return await generateURLForUIImage(contentType, withinAppGroupContainer: withinAppGroupContainer)
        } else {
            return await generateURLForGenericData(contentType, withinAppGroupContainer: withinAppGroupContainer)
        }
    }
    
    /// GUA FORK: the preferred type, unless that is a still picture and the item also offers a GIF or WebP that moves.
    func contentTypeToLoad() async -> PreferredContentType? {
        guard let preferredContentType else { return nil }
        
        guard preferredContentType.type.conforms(to: .image), !UTType.animatedImageTypes.contains(preferredContentType.type) else {
            return preferredContentType
        }
        
        for type in registeredContentTypes where UTType.animatedImageTypes.contains(type) {
            if let fileExtension = preferredFileExtension(for: type),
               let data = await loadData(for: type),
               await Self.isAnimated(data, as: type) {
                return .init(type: type, fileExtension: fileExtension)
            }
        }
        
        return preferredContentType
    }
    
    private func generateURLForUIImage(_ contentType: PreferredContentType, withinAppGroupContainer: Bool) async -> URL? {
        guard let uiImage = try? await loadItem(forTypeIdentifier: contentType.type.identifier) as? UIImage else {
            MXLog.error("Failed casting UIImage, invalid NSItemProvider: \(self)")
            return nil
        }
        
        let filename = if let suggestedName = suggestedName as NSString?,
                          // Suggestions are nice but their extension is `jpeg`
                          let filename = (suggestedName.deletingPathExtension as NSString).appendingPathExtension(contentType.fileExtension) {
            filename
        } else {
            "\(UUID().uuidString).\(contentType.fileExtension)"
        }
        
        return await Self.writePNGData(of: uiImage,
                                       filename: filename,
                                       withinAppGroupContainer: withinAppGroupContainer,
                                       providerDescription: description)
    }
    
    private func generateURLForGenericData(_ contentType: PreferredContentType, withinAppGroupContainer: Bool) async -> URL? {
        guard let shareData = await loadData(for: contentType.type) else {
            MXLog.error("Invalid share data")
            return nil
        }
        
        let isAnimated = await Self.isAnimated(shareData, as: contentType.type)
        let isUnnamedGIF = suggestedName == nil && (isAnimated || contentType.type == .gif)
        
        let filename = if isUnnamedGIF {
            "GIF.\(contentType.fileExtension)"
        } else if isAnimated,
                  let suggestedName = suggestedName as NSString?,
                  let suggestedType = UTType(filenameExtension: suggestedName.pathExtension),
                  suggestedType.conforms(to: .image), suggestedType != contentType.type {
            // The name is the one of the still picture that was offered as well.
            "\(suggestedName.deletingPathExtension).\(contentType.fileExtension)"
        } else if let suggestedName = suggestedName as NSString?,
                  suggestedName.hasPathExtension {
            suggestedName as String
        } else if let suggestedName {
            "\(suggestedName).\(contentType.fileExtension)"
        } else {
            "\(UUID().uuidString).\(contentType.fileExtension)"
        }
        
        // Several unnamed GIFs can be stored at once, and the others would be overwritten.
        return await Self.writeData(shareData,
                                    filename: filename,
                                    withinAppGroupContainer: withinAppGroupContainer,
                                    inUniqueFolder: isUnnamedGIF,
                                    providerDescription: description)
    }
    
    private func loadData(for type: UTType) async -> Data? {
        let providerDescription = description
        return await withCheckedContinuation { continuation in
            _ = loadDataRepresentation(for: type) { data, error in
                if let error {
                    MXLog.error("Failed processing NSItemProvider: \(providerDescription) with error: \(error)")
                    continuation.resume(returning: nil)
                    return
                }
                
                guard let data else {
                    MXLog.error("Invalid NSItemProvider data: \(providerDescription)")
                    continuation.resume(returning: nil)
                    return
                }
                
                continuation.resume(returning: data)
            }
        }
    }
    
    // The next 3 methods are static as NSItemProvider isn't Sendable.
    
    @concurrent private static func isAnimated(_ data: Data, as type: UTType) async -> Bool {
        guard UTType.animatedImageTypes.contains(type) else { return false }
        return UTType.animatedImageType(of: CGImageSourceCreateWithData(data as CFData, nil)) == type
    }
    
    @concurrent private static func writePNGData(of image: UIImage,
                                                 filename: String,
                                                 withinAppGroupContainer: Bool,
                                                 providerDescription: String) async -> URL? {
        guard let pngData = image.pngData() else {
            MXLog.error("Failed extracting PNG data out of the UIImage")
            return nil
        }
        
        return await writeData(pngData,
                               filename: filename,
                               withinAppGroupContainer: withinAppGroupContainer,
                               providerDescription: providerDescription)
    }
    
    @concurrent private static func writeData(_ data: Data,
                                              filename: String,
                                              withinAppGroupContainer: Bool,
                                              inUniqueFolder: Bool = false,
                                              providerDescription: String) async -> URL? {
        do {
            return try FileManager.default.writeDataToTemporaryDirectory(data: data,
                                                                         fileName: filename,
                                                                         withinAppGroupContainer: withinAppGroupContainer,
                                                                         inUniqueFolder: inUniqueFolder)
        } catch {
            MXLog.error("Failed storing NSItemProvider data \(providerDescription) with error: \(error)")
            return nil
        }
    }
    
    var isSupportedForPasteOrDrop: Bool {
        preferredContentType != nil
    }
    
    var preferredContentType: PreferredContentType? {
        let supportedContentTypes = registeredContentTypes
            .filter { isMimeTypeSupported($0.preferredMIMEType) || isIdentifierSupported($0.identifier) }
        
        // If we can't find any supported types but we do find a fileURL, use
        // the sibling type that provides a correct file extension for it.
        // Return nil otherwise which will make it be inserted into the composer as text.
        guard !supportedContentTypes.isEmpty else {
            guard registeredContentTypes.contains(where: { $0.conforms(to: .fileURL) }) else {
                return nil
            }
            
            for type in registeredContentTypes {
                if let fileExtension = type.preferredFilenameExtension {
                    return .init(type: type, fileExtension: fileExtension)
                }
            }
            
            return nil
        }
        
        // Have .jpeg take priority over .heic
        if supportedContentTypes.contains(.jpeg) {
            guard let fileExtension = preferredFileExtension(for: .jpeg) else {
                return nil
            }
            
            return .init(type: .jpeg, fileExtension: fileExtension)
        }
        
        guard let preferredContentType = supportedContentTypes.first,
              let fileExtension = preferredFileExtension(for: preferredContentType) else {
            return nil
        }
        
        return .init(type: preferredContentType, fileExtension: fileExtension)
    }
    
    private func preferredFileExtension(for contentType: UTType) -> String? {
        if let fileExtension = contentType.preferredFilenameExtension {
            return fileExtension
        }
        
        switch contentType.identifier {
        case UTType.image.identifier:
            return "png"
        default:
            return nil
        }
    }
    
    private func isIdentifierSupported(_ identifier: String?) -> Bool {
        // Don't filter out generic public.image content as screenshots are in this format
        // and we can convert them to a PNG ourselves.
        identifier == UTType.image.identifier
    }
    
    private func isMimeTypeSupported(_ mimeType: String?) -> Bool {
        guard let mimeType else {
            return false
        }
        
        // Prevents media upload triggering for text copied from Notes.app #1247
        if mimeType == "application/x-webarchive" {
            return false
        }
        
        return mimeType.hasPrefix("application/") ||
            mimeType.hasPrefix("audio/") ||
            mimeType.hasPrefix("image/") ||
            mimeType.hasPrefix("video/")
    }
}

nonisolated extension UTType {
    /// GUA FORK: the types that are sent as they are when they hold more than one frame.
    static let animatedImageTypes: Set<UTType> = [.gif, .webP]
    
    /// Which of the `animatedImageTypes` a picture with more than one frame has. This goes by the bytes,
    /// as the name of a file and the type an app offers can both be wrong.
    static func animatedImageType(of imageSource: CGImageSource?) -> UTType? {
        guard let imageSource,
              let identifier = CGImageSourceGetType(imageSource) as String?,
              let type = UTType(identifier),
              animatedImageTypes.contains(type),
              CGImageSourceGetCount(imageSource) > 1 else {
            return nil
        }
        return type
    }
}

extension NSString {
    /// `NSString.pathExtension` returns the trailing dot-segment regardless of whether
    /// it's a real extension, and `UTType(filenameExtension:)` synthesises a `dyn.*`
    /// placeholder for unknown ones instead of returning nil — so check both.
    var hasPathExtension: Bool {
        guard !pathExtension.isEmpty,
              let type = UTType(filenameExtension: pathExtension) else {
            return false
        }
        return !type.isDynamic
    }
}
