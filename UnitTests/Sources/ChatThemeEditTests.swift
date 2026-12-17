//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

final class ChatThemeEditTests {
    @Test
    func sharedEditFixtures() throws {
        let cases = try #require(Self.fixtures()["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        
        for fixture in cases {
            let name = try #require(fixture["name"] as? String)
            let edit = try Self.edit(from: #require(fixture["edit"] as? [String: Any]))
            let current = try Self.content(of: fixture, objectKey: "current", jsonKey: "current_json")
            let expectedContent = try #require(fixture["expected"] as? [String: Any])
            let expected = try #require(ChatThemeContent.canonicalJSON(expectedContent))
            
            var targets: [ChatThemeEditTarget] = [.room(defaultContent: nil, showsLocalDefaultPhoto: false), .accountData]
            if fixture["target"] as? String == "room" {
                let defaultContent = try Self.content(of: fixture, objectKey: "default", jsonKey: "default_json")
                targets = [.room(defaultContent: defaultContent, showsLocalDefaultPhoto: false)]
            }
            
            for target in targets {
                #expect(edit.content(applyingTo: current, target: target) == expected, "\(name), \(target)")
            }
        }
    }
    
    @Test
    func sharedIdentityFixtures() throws {
        let cases = try #require(Self.fixtures()["identity_cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        
        for fixture in cases {
            let name = try #require(fixture["name"] as? String)
            let identity = try ChatThemeContent.identity(Self.content(of: fixture, objectKey: "content", jsonKey: "content_json"))
            
            if let expected = fixture["expected"] as? String {
                #expect(expected == ChatThemeContent.noWallpaperIdentity, "\(name)")
                #expect(identity == expected, "\(name)")
            }
            if let sameAs = fixture["same_as"] as? [String: Any] {
                #expect(identity == ChatThemeContent.identity(sameAs), "\(name)")
            }
            if let differsFrom = fixture["differs_from"] as? [String: Any] {
                #expect(identity != ChatThemeContent.identity(differsFrom), "\(name)")
            }
        }
    }
    
    @Test
    func tilesAndRemovalAreWrittenAsTheEncoderWritesThem() {
        let theme = ChatTheme(wallpaper: .art(.glassDrops), bubble: .purple, bubbleDark: .pink)
        let current = #"{"art":"future-artwork","bubble":"blue","fallback_preset":"night","kind":"art","motion":"slow","v":1}"#
        
        #expect(ChatThemeEdit.theme(theme).content(applyingTo: current, target: .accountData) == theme.contentJSON)
        #expect(ChatThemeEdit.remove.content(applyingTo: current, target: .accountData) == "{}")
    }
    
    @Test
    func aPhotoIsWrittenAsTheEncoderWritesIt() {
        let photo = ChatBackground.Photo.mock
        let expected = ChatTheme(wallpaper: .photo(photo), bubble: .teal).contentJSON
        
        #expect(ChatThemeEdit.wallpaper(.photo(photo)).content(applyingTo: #"{"bubble":"teal","kind":"none","v":1}"#, target: .accountData) == expected)
    }
    
    @Test
    func aChatFollowingADefaultWithALocalPhotoTakesOnlyItsBubbles() {
        let defaultContent = #"{"bubble":"purple","kind":"preset","preset":"forest","v":1}"#
        let target = ChatThemeEditTarget.room(defaultContent: defaultContent, showsLocalDefaultPhoto: true)
        
        #expect(ChatThemeEdit.bubbles(ChatBubblePair(.green)).content(applyingTo: nil, target: target) == #"{"bubble":"green","kind":"none","v":1}"#)
        #expect(ChatThemeEdit.wallpaper(.preset(.mint)).content(applyingTo: "{}", target: target) == #"{"bubble":"purple","kind":"preset","preset":"mint","v":1}"#)
    }
    
    @Test
    func emptyDefaultContentCountsAsNoDefault() {
        let target = ChatThemeEditTarget.room(defaultContent: "{}", showsLocalDefaultPhoto: false)
        
        #expect(ChatThemeEdit.bubbles(ChatBubblePair(.green)).content(applyingTo: nil, target: target) == #"{"bubble":"green","kind":"none","v":1}"#)
    }
    
    @Test
    func onlyContentThisBuildShowsAsStoredIsUnderstood() {
        #expect(ChatThemeContent.isUnderstood(nil))
        #expect(ChatThemeContent.isUnderstood("{}"))
        #expect(ChatThemeContent.isUnderstood(ChatTheme(wallpaper: .preset(.sky), bubble: .blue).contentJSON))
        #expect(ChatThemeContent.isUnderstood(ChatTheme(wallpaper: .art(.glassDrops)).contentJSON))
        #expect(ChatThemeContent.isUnderstood(#"{"art":"photo-yukon-sun","bubble":"orange","fallback_preset":"sky","kind":"art","v":1}"#))
        #expect(ChatThemeContent.isUnderstood(ChatTheme(wallpaper: .photo(.mock)).contentJSON))
        #expect(ChatThemeContent.isUnderstood(#"{"bubble":"magenta","kind":"none","v":1}"#))
        
        #expect(!ChatThemeContent.isUnderstood("{not json"))
        #expect(!ChatThemeContent.isUnderstood(#"{"art":"future-artwork","fallback_preset":"night","kind":"art","v":1}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"art":"river-bends","fallback_preset":"mint","kind":"art","v":1}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"art":"Photo-Yukon-Sun","fallback_preset":"sky","kind":"art","v":1}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"art":"photo-yukon-sun","fallback_preset":"sky","kind":"art","v":2}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"kind":"preset","preset":"future-preset","v":1}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"fallback_preset":"mint","kind":"video","v":1}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"kind":"hologram","v":2}"#))
        #expect(!ChatThemeContent.isUnderstood(#"{"kind":"photo","photo":{"url":"https://example.org/photo.jpg"},"v":1}"#))
    }
    
    @Test
    func onlyUploadedPhotosMayBeWritten() {
        #expect(ChatThemeContent.hasOnlyUploadedPhoto("{}"))
        #expect(ChatThemeContent.hasOnlyUploadedPhoto(ChatTheme(wallpaper: .preset(.sky)).contentJSON))
        #expect(ChatThemeContent.hasOnlyUploadedPhoto(ChatTheme(wallpaper: .photo(.mock)).contentJSON))
        
        #expect(!ChatThemeContent.hasOnlyUploadedPhoto(#"{"kind":"photo","photo":{"url":"file:///photo.jpg"},"v":1}"#))
        #expect(!ChatThemeContent.hasOnlyUploadedPhoto(#"{"kind":"photo","photo":{},"v":1}"#))
        #expect(!ChatThemeContent.hasOnlyUploadedPhoto(#"{"kind":"photo","photo":"mxc://x/y","v":1}"#))
        #expect(!ChatThemeContent.hasOnlyUploadedPhoto(#"{"kind":"none","photo":null,"v":1}"#))
    }
    
    @Test
    func theRawContentDecidesWhatAChatStartsFrom() {
        #expect(!ChatThemeContent.hasOwnContent(nil))
        #expect(!ChatThemeContent.hasOwnContent("{}"))
        #expect(!ChatThemeContent.hasOwnContent("{not json"))
        #expect(ChatThemeContent.hasOwnContent(#"{"kind":"hologram","v":1}"#))
        #expect(ChatThemeContent.hasOwnContent(#"{"kind":"none","motion":"slow","v":1}"#))
        
        #expect(!ChatThemeContent.hasPhoto(nil))
        #expect(!ChatThemeContent.hasPhoto(ChatTheme(wallpaper: .preset(.sky), bubble: .purple).contentJSON))
        #expect(ChatThemeContent.hasPhoto(ChatTheme(wallpaper: .photo(.mock)).contentJSON))
        #expect(ChatThemeContent.hasPhoto(#"{"fallback_preset":"night","kind":"photo","photo":{"url":"mxc://x/y"},"v":2}"#))
        #expect(ChatThemeContent.hasPhoto(#"{"kind":"photo","v":1}"#))
        #expect(ChatThemeContent.hasPhoto(#"{"kind":"none","photo":null,"v":1}"#))
    }
    
    private static func fixtures() throws -> [String: Any] {
        let url = try #require(Bundle(for: Self.self).url(forResource: "chat-theme-edit-fixtures.json", withExtension: nil))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    
    private static func content(of fixture: [String: Any], objectKey: String, jsonKey: String) throws -> String? {
        if let json = fixture[jsonKey] as? String {
            return json
        }
        return try (fixture[objectKey] as? [String: Any]).map { try #require(ChatThemeContent.canonicalJSON($0)) }
    }
    
    private static func edit(from fixture: [String: Any]) throws -> ChatThemeEdit {
        if let bubbles = fixture["bubbles"] as? [String: Any] {
            return try .bubbles(ChatBubblePair(bubble(bubbles["bubble"]) ?? .standard, dark: bubble(bubbles["bubble_dark"])))
        }
        
        var content = try #require(fixture["wallpaper"] as? [String: Any])
        content["v"] = 1
        let wallpaper = ChatTheme(contentJSON: ChatThemeContent.canonicalJSON(content)).wallpaper
        #expect(wallpaper.isNone == (content["kind"] as? String == "none"))
        return .wallpaper(wallpaper)
    }
    
    private static func bubble(_ value: Any?) throws -> ChatBubbleColor? {
        try (value as? String).map { try #require(ChatBubbleColor(rawValue: $0)) }
    }
}
