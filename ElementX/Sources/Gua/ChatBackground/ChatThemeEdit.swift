//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Every write starts from the stored content, so what this build cannot read is kept.
nonisolated enum ChatThemeEdit: Hashable {
    case bubbles(ChatBubblePair)
    case wallpaper(ChatBackground)
    case theme(ChatTheme)
    case remove
    
    var keepsWallpaper: Bool {
        guard case .bubbles = self else { return false }
        return true
    }
    
    /// Whether the result depends on what is stored.
    var isPartial: Bool {
        switch self {
        case .bubbles, .wallpaper: true
        case .theme, .remove: false
        }
    }
}

nonisolated enum ChatThemeEditTarget {
    case room(defaultContent: String?, showsLocalDefaultPhoto: Bool)
    case accountData
}

nonisolated extension ChatThemeEdit {
    func content(applyingTo current: String?, target: ChatThemeEditTarget) -> String {
        switch self {
        case .theme(let theme):
            return theme.contentJSON
        case .remove:
            return ChatBackground.removedContent
        case .bubbles(let bubbles):
            var content = ChatThemeContent.base(current: current, target: target)
            content.setValue(bubbles.bubble == .standard ? nil : bubbles.bubble.rawValue, forKey: ChatThemeContent.bubbleKey)
            content.setValue(bubbles.bubbleDark?.rawValue, forKey: ChatThemeContent.bubbleDarkKey)
            return ChatThemeContent.writtenJSON(content)
        case .wallpaper(let wallpaper):
            let base = ChatThemeContent.base(current: current, target: target)
            var content = wallpaper.contentKeys
            content[ChatThemeContent.versionKey] = 1
            if ChatThemeContent.isVersion1(base) {
                content.setValue(base[ChatThemeContent.bubbleKey], forKey: ChatThemeContent.bubbleKey)
                content.setValue(base[ChatThemeContent.bubbleDarkKey], forKey: ChatThemeContent.bubbleDarkKey)
            }
            return ChatThemeContent.writtenJSON(content)
        }
    }
}

nonisolated enum ChatThemeContent {
    static let noWallpaperIdentity = "none"
    
    fileprivate static let versionKey = "v"
    fileprivate static let bubbleKey = "bubble"
    fileprivate static let bubbleDarkKey = "bubble_dark"
    private static let kindKey = "kind"
    private static let photoKey = "photo"
    private static let removedForm = #"{"kind":"none","v":1}"#
    
    private static var noWallpaper: [String: Any] {
        [versionKey: 1, kindKey: "none"]
    }
    
    static func identity(_ contentJSON: String?) -> String {
        identity(object(contentJSON))
    }
    
    static func identity(_ content: [String: Any]?) -> String {
        guard var content, !content.isEmpty,
              !(isVersion1(content) && content[kindKey] as? String == "none") else {
            return noWallpaperIdentity
        }
        content.removeValue(forKey: bubbleKey)
        content.removeValue(forKey: bubbleDarkKey)
        return canonicalJSON(content) ?? noWallpaperIdentity
    }
    
    /// False when this build draws something other than what is stored, such as a fallback.
    static func isUnderstood(_ contentJSON: String?) -> Bool {
        guard let contentJSON else { return true }
        guard let content = object(contentJSON) else { return false }
        guard !content.isEmpty else { return true }
        guard isVersion1(content) else { return false }
        
        return switch (content[kindKey] as? String ?? "", ChatTheme(contentJSON: contentJSON).wallpaper) {
        case ("none", .none), ("photo", .photo), ("art", .art):
            true
        case ("preset", .preset(let preset)):
            content["preset"] as? String == preset.rawValue
        default:
            false
        }
    }
    
    /// Compared as written, since unknown content can draw like its fallback.
    static func isSame(_ contentJSON: String?, as otherJSON: String) -> Bool {
        guard let content = object(contentJSON), let other = object(otherJSON) else { return false }
        return canonicalJSON(content) == canonicalJSON(other)
    }
    
    static func hasOnlyUploadedPhoto(_ contentJSON: String) -> Bool {
        guard let photo = object(contentJSON)?[photoKey] else { return true }
        // JSON null arrives as NSNull and is refused like any non-object.
        return ((photo as? [String: Any])?["url"] as? String)?.hasPrefix("mxc://") == true
    }
    
    /// True even for content this build shows as no theme.
    static func hasOwnContent(_ contentJSON: String?) -> Bool {
        ownContent(contentJSON) != nil
    }
    
    static func hasPhoto(_ contentJSON: String?) -> Bool {
        guard let content = ownContent(contentJSON) else { return false }
        return hasPhoto(content)
    }
    
    static func object(_ contentJSON: String?) -> [String: Any]? {
        guard let contentJSON else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(contentJSON.utf8))) as? [String: Any]
    }
    
    static func canonicalJSON(_ content: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: normalized(content), options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    fileprivate static func base(current: String?, target: ChatThemeEditTarget) -> [String: Any] {
        if let current = ownContent(current) {
            return current
        }
        
        switch target {
        case .accountData:
            return noWallpaper
        case .room(let defaultContent, let showsLocalDefaultPhoto):
            guard let defaultContent = ownContent(defaultContent) else { return noWallpaper }
            
            // The default's photo stays private, so a chat takes only its bubbles.
            guard hasPhoto(defaultContent) || showsLocalDefaultPhoto else {
                return defaultContent
            }
            var base = noWallpaper
            if isVersion1(defaultContent) {
                base.setValue(defaultContent[bubbleKey], forKey: bubbleKey)
                base.setValue(defaultContent[bubbleDarkKey], forKey: bubbleDarkKey)
            }
            return base
        }
    }
    
    private static func ownContent(_ contentJSON: String?) -> [String: Any]? {
        guard let content = object(contentJSON), !content.isEmpty else { return nil }
        return content
    }
    
    private static func hasPhoto(_ content: [String: Any]) -> Bool {
        content[photoKey] != nil || content[kindKey] as? String == "photo"
    }
    
    fileprivate static func isVersion1(_ content: [String: Any]) -> Bool {
        guard let version = content[versionKey] as? NSNumber, !isBoolean(version) else { return false }
        return version.doubleValue == 1
    }
    
    /// Like the encoder, no wallpaper and no bubbles is written as `{}`.
    fileprivate static func writtenJSON(_ content: [String: Any]) -> String {
        guard let json = canonicalJSON(content), json != removedForm else { return ChatBackground.removedContent }
        return json
    }
    
    /// Room versions 6 and later refuse floats in events.
    private static func normalized(_ value: Any) -> Any {
        switch value {
        case let object as [String: Any]:
            return object.mapValues(normalized)
        case let array as [Any]:
            return array.map(normalized)
        case let number as NSNumber:
            guard !isBoolean(number), CFNumberIsFloatType(number as CFNumber), let integer = Int(exactly: number.doubleValue) else {
                return number
            }
            return integer
        default:
            return value
        }
    }
    
    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

private nonisolated extension Dictionary where Key == String, Value == Any {
    mutating func setValue(_ value: Any?, forKey key: String) {
        if let value {
            self[key] = value
        } else {
            removeValue(forKey: key)
        }
    }
}
