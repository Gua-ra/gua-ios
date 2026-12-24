//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing
import UniformTypeIdentifiers

struct NSItemProviderTests {
    // MARK: - hasPathExtension
    
    @Test
    func hasPathExtensionRecognisesRegisteredExtensions() {
        #expect(("IMG_1234.jpg" as NSString).hasPathExtension)
        #expect(("photo.png" as NSString).hasPathExtension)
        #expect(("clip.heic" as NSString).hasPathExtension)
        #expect(("doc.pdf" as NSString).hasPathExtension)
    }
    
    @Test
    func hasPathExtensionRejectsDateLikeTrailingSegments() {
        // iOS screenshot drags expose a `suggestedName` like
        // `Screenshot 2026-05-22 at 14.49.40`, whose `pathExtension` is `"40"`.
        // `UTType(filenameExtension:)` synthesises a `dyn.*` placeholder for that —
        // it must not be treated as a real extension.
        #expect(!("Screenshot 2026-05-22 at 14.49.40" as NSString).hasPathExtension)
        #expect(!("report 2025.10" as NSString).hasPathExtension)
        #expect(!("v1.2.3" as NSString).hasPathExtension)
    }
    
    @Test
    func hasPathExtensionRejectsAbsentExtension() {
        #expect(!("plainname" as NSString).hasPathExtension)
        #expect(!("" as NSString).hasPathExtension)
        #expect(!("trailing dot." as NSString).hasPathExtension)
    }
    
    // MARK: - storeData()
    
    @Test
    func storeDataAppendsExtensionWhenSuggestedNameLooksLikeAScreenshot() async throws {
        let imageURL = try #require(Bundle(for: BundleAnchor.self).url(forResource: "test_image.png", withExtension: nil),
                                    "Failed retrieving fixture")
        guard let provider = NSItemProvider(contentsOf: imageURL) else {
            Issue.record("Failed creating the item provider")
            return
        }
        provider.suggestedName = "Screenshot 2026-05-22 at 14.49.40"
        
        let storedURL = try #require(await provider.storeData())
        
        #expect(storedURL.pathExtension == "png")
        #expect(storedURL.deletingPathExtension().lastPathComponent == "Screenshot 2026-05-22 at 14.49.40")
    }
    
    @Test
    func storeDataPreservesSuggestedNameWithRealExtension() async throws {
        let imageURL = try #require(Bundle(for: BundleAnchor.self).url(forResource: "test_image.png", withExtension: nil),
                                    "Failed retrieving fixture")
        guard let provider = NSItemProvider(contentsOf: imageURL) else {
            Issue.record("Failed creating the item provider")
            return
        }
        provider.suggestedName = "IMG_1234.png"
        
        let storedURL = try #require(await provider.storeData())
        
        #expect(storedURL.lastPathComponent == "IMG_1234.png")
    }
    
    /// GUA FORK: web clients show a picture whose name has no extension as a file to download.
    @Test(arguments: [nil, "Happy Birthday", "Happy Birthday.gif"])
    func storeDataNamesAGIFWithItsExtension(suggestedName: String?) async throws {
        let gif = Data("GIF89a".utf8)
        let provider = NSItemProvider(item: gif as NSData, typeIdentifier: UTType.gif.identifier)
        provider.suggestedName = suggestedName
        
        let storedURL = try #require(await provider.storeData())
        
        #expect(try Data(contentsOf: storedURL) == gif)
        #expect(storedURL.lastPathComponent == (suggestedName == nil ? "GIF.gif" : "Happy Birthday.gif"))
    }
    
    // GUA FORK: a GIF or WebP that moves is stored as such.
    
    @Test
    func storeDataNamesAnUnnamedWebPOnlyWhenItMoves() async throws {
        let animatedURL = try #require(await makeProvider([(.webP, GifSenderTests.webp)]).storeData())
        #expect(animatedURL.lastPathComponent == "GIF.webp")
        #expect(try Data(contentsOf: animatedURL) == GifSenderTests.webp)
        
        let stillURL = try #require(await makeProvider([(.webP, GifSenderTests.stillWebP)]).storeData())
        #expect(UUID(uuidString: stillURL.deletingPathExtension().lastPathComponent) != nil)
        #expect(stillURL.pathExtension == "webp")
    }
    
    @Test
    func storeDataKeepsUnnamedGIFsApart() async throws {
        let first = Data("GIF89a first".utf8)
        let second = Data("GIF89a second".utf8)
        
        let firstURL = try #require(await makeProvider([(.gif, first)]).storeData())
        let secondURL = try #require(await makeProvider([(.gif, second)]).storeData())
        
        #expect(try Data(contentsOf: firstURL) == first)
        #expect(try Data(contentsOf: secondURL) == second)
    }
    
    @Test(arguments: [UTType.jpeg, .png, .image], [nil, "Happy Birthday", "Happy Birthday.jpeg"])
    func storeDataPrefersThePictureThatMoves(stillType: UTType, suggestedName: String?) async throws {
        for (type, data) in try [(UTType.gif, animatedGIF()), (.webP, GifSenderTests.webp)] {
            let provider = makeProvider([(stillType, Data("still".utf8)), (type, data)], suggestedName: suggestedName)
            
            let storedURL = try #require(await provider.storeData())
            
            let fileExtension = try #require(type.preferredFilenameExtension)
            #expect(try Data(contentsOf: storedURL) == data)
            #expect(storedURL.lastPathComponent == "\(suggestedName == nil ? "GIF" : "Happy Birthday").\(fileExtension)")
        }
    }
    
    @Test
    func storeDataKeepsTheJPEGNextToAPictureThatDoesNotMove() async throws {
        let jpeg = Data("still".utf8)
        let provider = makeProvider([(.webP, GifSenderTests.stillWebP), (.jpeg, jpeg)], suggestedName: "Happy Birthday.jpeg")
        
        let storedURL = try #require(await provider.storeData())
        
        #expect(try Data(contentsOf: storedURL) == jpeg)
        #expect(storedURL.lastPathComponent == "Happy Birthday.jpeg")
    }
    
    @Test
    func sharingAnUnnamedGIFLeavesNothingInTheAppGroup() async throws {
        let gif = Data("GIF89a".utf8)
        let sharedURL = try #require(await makeProvider([(.gif, gif)]).storeData(withinAppGroupContainer: true))
        let payload = ShareExtensionPayload.mediaFiles(roomID: nil, mediaFiles: [.init(url: sharedURL, suggestedName: sharedURL.lastPathComponent)])
        
        guard case let .mediaFiles(_, mediaFiles) = try payload.withDefaultTemporaryDirectory() else {
            Issue.record("Expected the shared file")
            return
        }
        
        let url = try #require(mediaFiles.first?.url)
        #expect(url.lastPathComponent == "GIF.gif")
        #expect(try Data(contentsOf: url) == gif)
        #expect(!FileManager.default.directoryExists(at: sharedURL.deletingLastPathComponent()))
    }
    
    // MARK: - Private
    
    private func makeProvider(_ representations: [(type: UTType, data: Data)], suggestedName: String? = nil) -> sending NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = suggestedName
        for (type, data) in representations {
            provider.registerDataRepresentation(for: type, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        return provider
    }
    
    private func animatedGIF() throws -> Data {
        let url = try #require(Bundle(for: BundleAnchor.self).url(forResource: "test_animated_image.gif", withExtension: nil))
        return try Data(contentsOf: url)
    }
}

/// `Bundle(for:)` requires a class; the enclosing test type is a struct, so we keep
/// a private anchor to scope the lookup to the unit test bundle.
private final class BundleAnchor { }
