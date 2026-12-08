//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
@testable import ElementX
import Foundation
import ImageIO
import SwiftUI
import Testing

final class ChatArtworkManifestTests {
    @Test
    func catalogMatchesTheManifest() throws {
        let entries = try Self.artworkEntries()
        #expect(entries.map { $0["id"] as? String } == ChatArtwork.allCases.map(\.id))
        
        for (artwork, entry) in zip(ChatArtwork.allCases, entries) {
            #expect(entry["section"] as? String == artwork.section.rawValue, "\(artwork.id)")
            #expect(entry["live"] as? Bool == artwork.isLive, "\(artwork.id)")
            #expect(entry["fallback_preset"] as? String == artwork.fallbackPreset.id, "\(artwork.id)")
            #expect(entry["files"] as? [String: String] == ["light": artwork.fileNames.light, "dark": artwork.fileNames.dark], "\(artwork.id)")
            
            let anchor = try #require(entry["anchor"] as? [String: Double])
            #expect(anchor == ["x": Double(artwork.anchor.x), "y": Double(artwork.anchor.y)], "\(artwork.id)")
            
            let bubble = try #require(entry["bubble"] as? [String: String])
            #expect(bubble["light"] == artwork.bubbles.bubble.id, "\(artwork.id)")
            #expect(bubble["dark"] == (artwork.bubbles.bubbleDark ?? artwork.bubbles.bubble).id, "\(artwork.id)")
            
            let credit = entry["credit"] as? [String: Any]
            #expect((credit == nil) == (artwork.credit == nil), "\(artwork.id)")
            #expect(credit?["author"] as? String == artwork.credit?.author, "\(artwork.id)")
            #expect(credit?["text"] as? String == artwork.credit?.text, "\(artwork.id)")
            #expect(credit?["licence"] as? String == artwork.credit?.licence.rawValue, "\(artwork.id)")
            #expect(credit?["licence_url"] as? String == artwork.credit?.licence.deedURL.absoluteString, "\(artwork.id)")
            #expect(credit?["source_url"] as? String == artwork.credit?.sourceURL?.absoluteString, "\(artwork.id)")
            #expect(credit?["modified"] as? String == (artwork.credit == nil ? nil : "cropped and resized"), "\(artwork.id)")
            #expect(entry["restricted"] as? Bool == (artwork.isRestricted ? true : nil), "\(artwork.id)")
        }
    }
    
    @Test
    func everyArtworkIsBundledAsListed() throws {
        let entries = try Self.artworkEntries()
        
        for (artwork, entry) in zip(ChatArtwork.allCases, entries) where !artwork.isRestricted {
            let hashes = try #require(entry["sha256"] as? [String: String])
            #expect(Set(hashes.keys) == Set([artwork.fileNames.light, artwork.fileNames.dark]), "\(artwork.id)")
            
            for (file, hash) in hashes {
                let url = try #require(ChatArtworkLoader.url(for: file), "\(file) is not in the app bundle")
                #expect(try Self.sha256(of: url) == hash, "\(file)")
                #expect(Self.pixelSize(of: url) == ChatArtwork.pixelSize, "\(file)")
            }
        }
    }
    
    /// CI builds the test host without the licensed store, so a restricted file here came from the repository.
    @Test
    func theTestHostHoldsNoRestrictedFile() throws {
        var names = Set<String>()
        var hashes = [String: String]()
        for entry in try Self.artworkEntries() where entry["restricted"] as? Bool == true {
            for (file, hash) in try #require(entry["sha256"] as? [String: String]) {
                names.insert(file.lowercased())
                hashes[hash] = file
            }
        }
        #expect(names == ["photo-maned-wolf-smiling.webp"])
        
        let enumerator = try #require(FileManager.default.enumerator(at: Bundle.main.bundleURL, includingPropertiesForKeys: [.isRegularFileKey]))
        var checked = 0
        for case let url as URL in enumerator where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            checked += 1
            #expect(!names.contains(url.lastPathComponent.lowercased()), "\(url.path)")
            // By bytes as well, so a copy under another name is caught too.
            let hash = try SHA256.hash(data: Data(contentsOf: url, options: .alwaysMapped)).map { String(format: "%02x", $0) }.joined()
            #expect(hashes[hash] == nil, "\(url.path) has the bytes of \(hashes[hash] ?? "")")
        }
        #expect(checked > 100)
    }
    
    @Test
    func restrictedArtworksAreAvailableOnlyWithTheirFile() {
        let unrestricted = ChatArtwork.allCases.filter { !$0.isRestricted }
        #expect(ChatArtwork.allCases.filter(\.isRestricted) == [.photoManedWolfSmiling])
        #expect(ChatArtwork.availableArtworks { _ in false } == unrestricted)
        #expect(ChatArtwork.availableArtworks { $0 == "photo-maned-wolf-smiling.webp" } == ChatArtwork.allCases)
        #expect(ChatArtwork.available == unrestricted)
    }
    
    @Test
    func anUnavailableArtworkIsLeftOutOfTheGalleryAndCreditsAndNamedAfterItsFallback() throws {
        let wolf = ChatBackground.art(.photoManedWolfSmiling)
        #expect(!ChatArtwork.photoManedWolfSmiling.isAvailable)
        #expect(!ChatArtwork.artworks(in: .photos).contains(.photoManedWolfSmiling))
        #expect(!ChatThemeGallerySection.all.flatMap(\.themes).contains { $0.wallpaper == wolf })
        #expect(!ChatWallpaperGallerySection.all.flatMap(\.wallpapers).contains(wolf))
        #expect(wolf.artwork == nil)
        
        let mint = ChatBackgroundPreset.mint.name
        #expect(ChatArtwork.photoManedWolfSmiling.fallbackPreset == .mint)
        #expect(wolf.displayName == mint)
        for colorScheme in [ColorScheme.light, .dark] {
            #expect(ChatTheme(wallpaper: wolf, bubbles: ChatArtwork.photoManedWolfSmiling.bubbles).displayName(in: colorScheme) == mint)
        }
        #expect(ChatBackground.art(.photoManedWolfStanding).displayName == ChatArtwork.photoManedWolfStanding.name)
        
        let featured = try #require(ChatThemeGallerySection.all.first { $0.id == .featured })
        for theme in featured.themes {
            if case .art(let artwork) = theme.wallpaper {
                #expect(!artwork.isRestricted, "\(artwork.id)")
            }
        }
    }
    
    @Test
    func anUnavailableArtworkDrawsItsFallbackPreset() throws {
        for colorScheme in [ColorScheme.light, .dark] {
            let artwork = try #require(Self.render(.art(.photoManedWolfSmiling), colorScheme: colorScheme))
            let fallback = try #require(Self.render(.preset(ChatArtwork.photoManedWolfSmiling.fallbackPreset), colorScheme: colorScheme))
            #expect(artwork == fallback, "\(colorScheme)")
        }
    }
    
    @Test
    func grainTileIsBundledAsListed() throws {
        let noise = try #require(Self.manifest()["noise"] as? [String: Any])
        let file = try #require(noise["file"] as? String)
        let url = try #require(ChatArtworkLoader.url(for: file))
        
        #expect(try Self.sha256(of: url) == noise["sha256"] as? String)
        #expect(ChatArtworkLoader.grainTile?.width == noise["width"] as? Int)
        #expect(ChatArtworkLoader.grainTile?.height == noise["height"] as? Int)
    }
    
    @Test
    func artworksDecodeAtTheRequestedSize() async throws {
        let request = ChatArtworkLoader.request(for: .glacierLake, colorScheme: .dark, filling: CGSize(width: 84, height: 149), displayScale: 2)
        #expect(request.file == "glacier-lake-dark.webp")
        #expect(request.maxPixelSize == 512)
        
        let image = try #require(await ChatArtworkLoader.loadImage(for: request))
        #expect(max(image.size.width, image.size.height) == 512)
        
        let fullScreen = ChatArtworkLoader.request(for: .glacierLake, colorScheme: .light, filling: CGSize(width: 1366, height: 1024), displayScale: 2)
        #expect(fullScreen.maxPixelSize == Int(ChatArtwork.pixelSize.height))
    }
    
    @Test
    func aPhotoLoadsOneImageForBothAppearances() {
        let tile = CGSize(width: 84, height: 149)
        let light = ChatArtworkLoader.request(for: .photoPeytoLake, colorScheme: .light, filling: tile, displayScale: 2)
        let dark = ChatArtworkLoader.request(for: .photoPeytoLake, colorScheme: .dark, filling: tile, displayScale: 2)
        
        #expect(light.file == "photo-peyto-lake.webp")
        #expect(dark == light)
    }
    
    private static func render(_ background: ChatBackground, colorScheme: ColorScheme) -> Data? {
        let view = ChatBackgroundView(background: background, mediaProvider: nil)
            .frame(width: 64, height: 128)
            .environment(\.colorScheme, colorScheme)
        return ImageRenderer(content: view).uiImage?.pngData()
    }
    
    private static func manifest() throws -> [String: Any] {
        let url = try #require(ChatArtworkLoader.url(for: "manifest.json"), "manifest.json is not in the app bundle")
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    
    private static func artworkEntries() throws -> [[String: Any]] {
        try #require(manifest()["artworks"] as? [[String: Any]])
    }
    
    private static func sha256(of url: URL) throws -> String {
        try SHA256.hash(data: Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }
    
    private static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return CGSize(width: width, height: height)
    }
}
