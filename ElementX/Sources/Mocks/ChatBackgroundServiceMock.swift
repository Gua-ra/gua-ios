//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

struct ChatBackgroundServiceMockConfiguration {
    var theme = ChatTheme.stock
    var defaultTheme = ChatTheme.stock
    var isThemeUnderstood = true
    var isDefaultThemeUnderstood = true
}

extension ChatBackgroundServiceMock {
    convenience init(_ configuration: ChatBackgroundServiceMockConfiguration) {
        self.init()
        
        let subject = CurrentValueSubject<ChatTheme, Never>(configuration.theme)
        let defaultSubject = CurrentValueSubject<ChatTheme, Never>(configuration.defaultTheme)
        
        themePublisherRoomIDReturnValue = subject.asCurrentValuePublisher()
        isThemeUnderstoodRoomIDReturnValue = configuration.isThemeUnderstood
        hasOwnThemeRoomIDClosure = { _ in ChatThemeContent.hasOwnContent(subject.value.contentJSON) }
        setRoomProxyClosure = { edit, _ in
            let target = ChatThemeEditTarget.room(defaultContent: defaultSubject.value.contentJSON, showsLocalDefaultPhoto: false)
            subject.send(ChatTheme(contentJSON: edit.content(applyingTo: subject.value.contentJSON, target: target)))
            return .success(())
        }
        
        underlyingDefaultThemePublisher = defaultSubject.asCurrentValuePublisher()
        isDefaultThemeUnderstood = configuration.isDefaultThemeUnderstood
        isDefaultThemePhoto = configuration.defaultTheme.wallpaper.photo != nil
        setDefaultThemeClosure = { edit in
            defaultSubject.send(ChatTheme(contentJSON: edit.content(applyingTo: defaultSubject.value.contentJSON, target: .accountData)))
            return .success(())
        }
        setLocalDefaultPhotoDimAlignXAlignYClosure = { upload, dim, alignX, alignY in
            let photo = ChatBackground.Photo(url: "file:///chat-theme-default-photo/mock.jpg",
                                             mimetype: ChatBackgroundPhotoUpload.mimetype,
                                             width: upload.width,
                                             height: upload.height,
                                             size: upload.data.count,
                                             blurhash: upload.blurhash,
                                             dim: dim,
                                             alignX: alignX,
                                             alignY: alignY)
            defaultSubject.send(ChatTheme(wallpaper: .photo(photo), bubbles: defaultSubject.value.bubbles))
            return .success(())
        }
    }
}

extension ChatBackground.Photo {
    static var mock: ChatBackground.Photo {
        .init(url: URL.mockMXCImage.absoluteString,
              mimetype: "image/jpeg",
              width: 2708,
              height: 2028,
              size: 412_337,
              blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj")
    }
}
