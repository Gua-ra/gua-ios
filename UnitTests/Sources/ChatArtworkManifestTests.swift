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
            #expect(entry["still_time"] as? Double == artwork.stillTime, "\(artwork.id)")
            
            let files = try #require(entry["files"] as? [String: String])
            #expect(files["light"] == artwork.fileName(for: .light), "\(artwork.id)")
            #expect(files["dark"] == artwork.fileName(for: .dark), "\(artwork.id)")
            #expect((files["light"] != files["dark"]) == artwork.hasDarkFile, "\(artwork.id)")
            #expect(files["msl"] == artwork.shaderFileName, "\(artwork.id)")
            #expect(files["plate_light"] == artwork.plateFileNames?.light, "\(artwork.id)")
            #expect(files["plate_dark"] == artwork.plateFileNames?.dark, "\(artwork.id)")
            
            let anchor = try #require(entry["anchor"] as? [String: Double])
            #expect(anchor == ["x": Double(artwork.anchor.x), "y": Double(artwork.anchor.y)], "\(artwork.id)")
            
            let bubble = try #require(entry["bubble"] as? [String: String])
            #expect(bubble["light"] == artwork.bubbles.bubble.id, "\(artwork.id)")
            #expect(bubble["dark"] == (artwork.bubbles.bubbleDark ?? artwork.bubbles.bubble).id, "\(artwork.id)")
            
            let credit = entry["credit"] as? [String: Any]
            let creditDark = entry["credit_dark"] as? [String: Any]
            Self.expect(artwork.credit(for: .light), matches: credit, "\(artwork.id) light")
            Self.expect(artwork.credit(for: .dark), matches: creditDark ?? credit, "\(artwork.id) dark")
            #expect((creditDark != nil) == (artwork.creditDark != nil), "\(artwork.id)")
            #expect(entry["restricted"] as? Bool == (artwork.isRestricted ? true : nil), "\(artwork.id)")
        }
    }
    
    @Test
    func everyPhotoFileHasAnAuthorAndALicence() throws {
        let manifestCredits = try Self.manifestCredits()
        #expect(manifestCredits.count == Self.catalogCredits.count)
        
        for (name, credit) in manifestCredits {
            #expect(!(credit["author"] as? String ?? "").isEmpty, "\(name)")
            #expect(!(credit["licence"] as? String ?? "").isEmpty, "\(name)")
        }
        for (name, credit) in Self.catalogCredits {
            #expect(!credit.author.isEmpty, "\(name)")
            #expect(!credit.licence.rawValue.isEmpty && !credit.licence.name.isEmpty, "\(name)")
        }
    }
    
    @Test
    func everyCreditLinkIsHTTPSToALicenceOrPhotoSite() throws {
        for (name, credit) in try Self.manifestCredits() {
            for key in ["licence_url", "source_url"] {
                if let link = credit[key] as? String {
                    Self.expectAllowedLink(link, "\(name) \(key)")
                }
            }
        }
        for (name, credit) in Self.catalogCredits {
            for url in [credit.licence.deedURL, credit.sourceURL].compactMap(\.self) {
                Self.expectAllowedLink(url.absoluteString, name)
            }
        }
    }
    
    @Test
    func noCreditLinksToACodeRepository() throws {
        var checked = 0
        for (name, credit) in try Self.manifestCredits() {
            // Every text field, so a link added under any key is caught.
            for link in Self.links(in: credit.values.compactMap { $0 as? String }) {
                checked += 1
                #expect(!Self.isRepositoryLink(link), "\(name): \(link)")
            }
        }
        for (name, credit) in Self.catalogCredits {
            let texts = [credit.licence.deedURL?.absoluteString, credit.sourceURL?.absoluteString, credit.text, credit.author].compactMap(\.self)
            for link in Self.links(in: texts) {
                checked += 1
                #expect(!Self.isRepositoryLink(link), "\(name): \(link)")
            }
        }
        #expect(checked > 0)
    }
    
    @Test
    func allRightsReservedAlwaysComesWithABundledNoticeAndNoLink() throws {
        let allRightsReserved = ChatArtwork.Licence.allRightsReserved
        let manifestCredits = try Self.manifestCredits().filter { $0.credit["licence"] as? String == allRightsReserved.rawValue }
        let catalogCredits = Self.catalogCredits.filter { $0.credit.licence == allRightsReserved }
        #expect(!manifestCredits.isEmpty)
        #expect(manifestCredits.map(\.name) == catalogCredits.map(\.name))
        
        for (name, credit) in manifestCredits {
            #expect(credit["licence_url"] is NSNull, "\(name) has the licence link \(credit["licence_url"] ?? "nil")")
            let id = credit["licence_notice"] as? String
            #expect(id.flatMap { ChatArtwork.LicenceNotice(rawValue: $0) } != nil, "\(name) has no notice this app bundles: \(id ?? "nil")")
        }
        for (name, credit) in catalogCredits {
            #expect(credit.notice != nil, "\(name) has no notice")
            #expect(credit.licence.deedURL == nil, "\(name) links to \(credit.licence.deedURL?.absoluteString ?? "")")
        }
        for notice in ChatArtwork.LicenceNotice.allCases {
            #expect(!notice.copyright.isEmpty && !notice.terms.isEmpty, "\(notice.rawValue)")
        }
    }
    
    @Test
    func aliasesMatchTheManifest() throws {
        let aliases = try #require(Self.manifest()["aliases"] as? [String: String])
        let listed = try Set(Self.artworkEntries().compactMap { $0["id"] as? String })
        
        #expect(ChatArtwork.aliases.mapValues(\.id) == aliases)
        #expect(listed.isSuperset(of: aliases.values))
        #expect(listed.isDisjoint(with: aliases.keys))
    }
    
    @Test
    func everyArtworkIsBundledAsListed() throws {
        for entry in try Self.artworkEntries() where entry["restricted"] as? Bool != true {
            let id = try #require(entry["id"] as? String)
            let files = try #require(entry["files"] as? [String: String])
            let hashes = try #require(entry["sha256"] as? [String: String])
            #expect(Set(hashes.keys) == Set(files.values), "\(id)")
            
            for file in Self.shippedFiles(of: files) {
                let url = try #require(ChatArtworkLoader.url(for: file), "\(file) is not in the app bundle")
                #expect(try Self.sha256(of: url) == hashes[file], "\(file)")
                if file.hasSuffix(".webp") {
                    #expect(Self.pixelSize(of: url) == ChatArtwork.pixelSize, "\(file)")
                }
            }
        }
    }
    
    @Test
    func theFolderHoldsOnlyListedFiles() throws {
        let noise = try #require(Self.manifest()["noise"] as? [String: Any])
        var listed = try Set(["manifest.json", #require(noise["file"] as? String)])
        for entry in try Self.artworkEntries() where entry["restricted"] as? Bool != true {
            try listed.formUnion(Self.shippedFiles(of: #require(entry["files"] as? [String: String])))
        }
        
        let folder = try #require(Bundle.main.url(forResource: ChatArtwork.folder, withExtension: nil))
        let found = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        #expect(Set(found.map(\.lastPathComponent)) == listed)
    }
    
    @Test
    func platesAreListedExactlyWhereAShaderReadsThem() throws {
        for entry in try Self.artworkEntries() {
            let id = try #require(entry["id"] as? String)
            let files = try #require(entry["files"] as? [String: String])
            
            var readsPlate = false
            if let shader = files["msl"] {
                let url = try #require(ChatArtworkLoader.url(for: shader), "\(shader) is not in the app bundle")
                readsPlate = try String(contentsOf: url, encoding: .utf8).contains("u_plate")
            }
            let expected = readsPlate ? ["plate_light": "\(id)-plate-light.webp", "plate_dark": "\(id)-plate-dark.webp"] : [:]
            #expect(files.filter { $0.key.hasPrefix("plate") } == expected, "\(id)")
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
    func anUnavailableArtworkDrawsItsFallbackPreset() {
        #expect(ChatBackground.art(.photoManedWolfSmiling).drawn == .preset(.mint))
        #expect(ChatBackground.art(.photoManedWolfStanding).drawn == .art(.photoManedWolfStanding))
        #expect(ChatBackground.preset(.ocean).drawn == .preset(.ocean))
        #expect(ChatBackground.none.drawn == .none)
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
    func aPhotoWithOneFileLoadsItOnceForBothAppearances() {
        let tile = CGSize(width: 84, height: 149)
        let light = ChatArtworkLoader.request(for: .photoPeytoLake, colorScheme: .light, filling: tile, displayScale: 2)
        let dark = ChatArtworkLoader.request(for: .photoPeytoLake, colorScheme: .dark, filling: tile, displayScale: 2)
        
        #expect(light.file == "photo-peyto-lake.webp")
        #expect(dark == light)
    }
    
    @Test
    func aPhotoWithADarkFileShowsEachFileWithItsCredit() throws {
        let photo = ChatArtwork.photoLencoisLagoon
        let frame = CGSize(width: 402, height: 874)
        let light = ChatArtworkLoader.request(for: photo, colorScheme: .light, filling: frame, displayScale: 3)
        let dark = ChatArtworkLoader.request(for: photo, colorScheme: .dark, filling: frame, displayScale: 3)
        #expect(light.file == "photo-lencois-lagoon-light.webp")
        #expect(dark.file == "photo-lencois-lagoon-dark.webp")
        
        let lightSource = try #require(photo.credit(for: .light)?.sourceURL?.absoluteString)
        let darkSource = try #require(photo.credit(for: .dark)?.sourceURL?.absoluteString)
        #expect(lightSource.contains("Lagoon_in_curved_sanddunes"))
        #expect(darkSource.contains("Sand_dunes_before_sunset"))
        
        #expect(ChatArtwork.photoPeytoLake.credit(for: .dark) == ChatArtwork.photoPeytoLake.credit(for: .light))
    }
    
    private static func manifest() throws -> [String: Any] {
        let url = try #require(ChatArtworkLoader.url(for: "manifest.json"), "manifest.json is not in the app bundle")
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    
    static func artworkEntries() throws -> [[String: Any]] {
        try #require(manifest()["artworks"] as? [[String: Any]])
    }
    
    /// The manifest is shared with Android, whose shaders don't ship here.
    private static func shippedFiles(of files: [String: String]) -> Set<String> {
        Set(files.values.filter { !$0.hasSuffix(".agsl") })
    }
    
    /// Each photo's credit, and its dark file's own credit where it has one.
    private static func manifestCredits() throws -> [(name: String, credit: [String: Any])] {
        var credits = [(name: String, credit: [String: Any])]()
        for entry in try artworkEntries() where entry["section"] as? String == ChatArtwork.Section.photos.rawValue {
            let id = try #require(entry["id"] as? String)
            try credits.append(("\(id) light", #require(entry["credit"] as? [String: Any], "\(id) has no credit")))
            if let dark = entry["credit_dark"] as? [String: Any] {
                credits.append(("\(id) dark", dark))
            }
        }
        return credits
    }
    
    /// Restricted photos included, as their credits ship in every build.
    private static var catalogCredits: [(name: String, credit: ChatArtwork.Credit)] {
        var credits = [(name: String, credit: ChatArtwork.Credit)]()
        for photo in ChatArtwork.allCases where photo.isPhoto {
            if let credit = photo.credit {
                credits.append(("\(photo.id) light", credit))
            }
            if let creditDark = photo.creditDark {
                credits.append(("\(photo.id) dark", creditDark))
            }
        }
        return credits
    }
    
    private static func expectAllowedLink(_ link: String, _ name: String) {
        let components = URLComponents(string: link)
        #expect(components?.scheme == "https", "\(name): \(link)")
        #expect(["creativecommons.org", "commons.wikimedia.org", "nationalzoo.si.edu"].contains(components?.host), "\(name): \(link)")
    }
    
    private static func links(in texts: [String]) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return texts.flatMap { text in
            detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { $0.url?.absoluteString }
        }
    }
    
    private static func isRepositoryLink(_ link: String) -> Bool {
        guard let url = URL(string: link), let host = url.host()?.lowercased() else { return false }
        let codeHosts = ["github.com", "githubusercontent.com", "gitlab.com", "bitbucket.org", "codeberg.org"]
        if codeHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
            return true
        }
        // Self-hosted forges link files and history with these path segments.
        let repositorySegments: Set = ["blob", "tree", "raw", "src", "commit", "commits", "-"]
        return url.pathExtension == "git" || !repositorySegments.isDisjoint(with: url.pathComponents)
    }
    
    private static func expect(_ credit: ChatArtwork.Credit?, matches entry: [String: Any]?, _ name: String) {
        #expect((credit == nil) == (entry == nil), "\(name)")
        // By code points: Swift's == also accepts a decomposed accent, which Android and the web compare as different text.
        #expect(credit.map { Array($0.author.unicodeScalars) } == (entry?["author"] as? String).map { Array($0.unicodeScalars) }, "\(name)")
        #expect(credit?.text == entry?["text"] as? String, "\(name)")
        #expect(credit?.licence.rawValue == entry?["licence"] as? String, "\(name)")
        #expect(entry.map { $0["licence_url"] != nil } ?? true, "\(name) lists no licence_url")
        #expect(credit?.licence.deedURL?.absoluteString == entry?["licence_url"] as? String, "\(name)")
        #expect(credit?.notice?.rawValue == entry?["licence_notice"] as? String, "\(name)")
        #expect(credit?.sourceURL?.absoluteString == entry?["source_url"] as? String, "\(name)")
        #expect(entry?["modified"] as? String == (credit == nil ? nil : "cropped and resized"), "\(name)")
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
