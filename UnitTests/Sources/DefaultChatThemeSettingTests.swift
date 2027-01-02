//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
final class DefaultChatThemeSettingTests {
    private let aurora = ChatTheme(wallpaper: .preset(.aurora), bubble: .green)
    private let ocean = ChatTheme(wallpaper: .preset(.ocean), bubble: .teal)
    private let dusk = ChatTheme(wallpaper: .preset(.dusk), bubble: .orange)
    private let unknownArtwork = #"{"art":"future-artwork","bubble":"blue","fallback_preset":"night","kind":"art","v":1}"#
    private let photoUpload = ChatBackgroundPhotoUpload(data: Data(repeating: 7, count: 32), width: 300, height: 400, blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj")
    private let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    
    private var clientProxy: ClientProxyMock!
    private var cache: InMemoryChatBackgroundCache!
    private var localPhotoStore: ChatBackgroundLocalPhotoStore!
    private var setting: DefaultChatThemeSetting!
    
    init() throws {
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        localPhotoStore = ChatBackgroundLocalPhotoStore(sessionDataDirectory: sessionDirectory)
        clientProxy = ClientProxyMock(.init())
        cache = InMemoryChatBackgroundCache()
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
    }
    
    deinit {
        try? FileManager.default.removeItem(at: sessionDirectory)
    }
    
    @Test
    func cachedThemeIsShownBeforeTheStoreIsRead() {
        cache.defaultTheme = aurora.contentJSON
        
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        
        #expect(setting.themePublisher.value == aurora)
        #expect(!clientProxy.accountDataTypeCalled)
    }
    
    @Test
    func storedThemeIsReadAndCached() async {
        clientProxy.accountDataTypeReturnValue = .success(ocean.contentJSON)
        
        await setting.refresh()
        
        #expect(clientProxy.accountDataTypeReceivedType == "global.gua.chat_theme")
        #expect(setting.themePublisher.value == ocean)
        #expect(cache.defaultTheme == ocean.contentJSON)
    }
    
    @Test
    func emptyContentClearsTheDefault() async {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        clientProxy.accountDataTypeReturnValue = .success("{}")
        
        await setting.refresh()
        
        #expect(setting.themePublisher.value == .stock)
        #expect(cache.defaultTheme == "{}")
    }
    
    @Test
    func nothingStoredOnlyClearsTheCachedThemeAfterASync() async {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        clientProxy.accountDataTypeReturnValue = .success(nil)
        
        await setting.refresh()
        #expect(setting.themePublisher.value == aurora)
        
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == .stock)
    }
    
    @Test
    func readFailureKeepsTheTheme() async {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        clientProxy.accountDataTypeReturnValue = .failure(.forbiddenAccess)
        
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == aurora)
        #expect(cache.savedDefaultThemes.isEmpty)
    }
    
    @Test
    func writeShowsTheThemeBeforeTheServerAnswers() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.set(.theme(ocean)) }
        await gate.waitForWriters(1)
        
        #expect(setting.themePublisher.value == ocean)
        #expect(cache.defaultTheme == ocean.contentJSON)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.type == "global.gua.chat_theme")
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"bubble":"teal","kind":"preset","preset":"ocean","v":1}"#)
        
        gate.release()
        try await write.value.get()
        #expect(setting.themePublisher.value == ocean)
    }
    
    @Test
    func clearingWritesEmptyContentNeverADeletion() async throws {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        
        try await setting.set(.remove).get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == "{}")
        #expect(setting.themePublisher.value == .stock)
    }
    
    @Test
    func failedWritePutsThePreviousThemeBack() async {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        
        let result = await setting.set(.theme(ocean))
        
        #expect(result.isFailure)
        #expect(setting.themePublisher.value == aurora)
        #expect(cache.defaultTheme == aurora.contentJSON)
    }
    
    @Test
    func staleReadsDoNotUndoAWriteUntilItsEchoArrives() async {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        
        let write = Task { await setting.set(.theme(ocean)) }
        await gate.waitForWriters(1)
        
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == ocean)
        
        gate.release()
        _ = await write.value
        
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == ocean)
        
        clientProxy.accountDataTypeReturnValue = .success(ocean.contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == ocean)
        
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == dusk)
    }
    
    @Test
    func echoOfARoundedPhotoIsRecognised() async {
        var photo = ChatBackground.Photo.mock
        photo.alignX = 0.123456
        photo.dim = 0.15000000000000002
        let theme = ChatTheme(wallpaper: .photo(photo), bubble: .blue)
        
        _ = await setting.set(.theme(theme))
        #expect(setting.themePublisher.value == ChatTheme(contentJSON: theme.contentJSON))
        
        clientProxy.accountDataTypeReturnValue = .success(theme.contentJSON)
        await setting.refresh(afterSync: true)
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == dusk)
    }
    
    @Test
    func newerThemeFromAnotherDeviceWinsOnceTheEchoTimesOut() async {
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore, echoTimeout: 0)
        
        _ = await setting.set(.theme(ocean))
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == dusk)
    }
    
    @Test
    func confirmedWriteIsKeptWhileTheStoreHasNothingYet() async {
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore, echoTimeout: 0)
        clientProxy.accountDataTypeReturnValue = .success(nil)
        
        _ = await setting.set(.theme(ocean))
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == ocean)
    }
    
    @Test
    func overlappingWritesEndOnTheLastChoice() async {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let first = Task { await setting.set(.theme(ocean)) }
        await gate.waitForWriters(1)
        let second = Task { await setting.set(.theme(dusk)) }
        await Task.yield()
        #expect(setting.themePublisher.value == dusk)
        
        gate.release(.failure(.forbiddenAccess))
        await gate.waitForWriters(1)
        gate.release()
        _ = await first.value
        _ = await second.value
        
        #expect(setting.themePublisher.value == dusk)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == dusk.contentJSON)
    }
    
    @Test
    func storeIsReadAtStartThenAtMostOncePerSyncInterval() async throws {
        let syncUpdates = PassthroughSubject<ClientProxyAction, Never>()
        clientProxy.actionsPublisher = syncUpdates.eraseToAnyPublisher()
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore, syncThrottle: .milliseconds(500))
        clientProxy.accountDataTypeReturnValue = .success(nil)
        
        setting.start()
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        #expect(setting.themePublisher.value == aurora)
        
        for _ in 0..<10 {
            syncUpdates.send(.receivedSyncUpdate)
            syncUpdates.send(.receivedAuthError(isSoftLogout: true))
        }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount >= 2 && self.setting.themePublisher.value == .stock }
        
        try await Task.sleep(for: .milliseconds(600))
        #expect(clientProxy.accountDataTypeCallsCount == 2)
    }
    
    @Test
    func rawContentIsCachedAsStored() async {
        clientProxy.accountDataTypeReturnValue = .success(unknownArtwork)
        
        await setting.refresh(afterSync: true)
        
        #expect(cache.defaultTheme == unknownArtwork)
        #expect(setting.content == unknownArtwork)
    }
    
    @Test
    func bubbleChangeKeepsAnArtworkThisBuildDoesNotKnow() async throws {
        clientProxy.accountDataTypeReturnValue = .success(unknownArtwork)
        await setting.refresh(afterSync: true)
        
        try await setting.set(.bubbles(ChatBubblePair(.green))).get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"art":"future-artwork","bubble":"green","fallback_preset":"night","kind":"art","v":1}"#)
    }
    
    @Test
    func cachedRawContentIsTheBaseOfAWriteBeforeTheStoreIsRead() async throws {
        cache.defaultTheme = unknownArtwork
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        
        try await setting.set(.bubbles(ChatBubblePair(.blue, dark: .pink))).get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"art":"future-artwork","bubble":"blue","bubble_dark":"pink","fallback_preset":"night","kind":"art","v":1}"#)
    }
    
    @Test
    func photoThatIsNotUploadedIsNeverWritten() async {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        var photo = ChatBackground.Photo.mock
        photo.url = sessionDirectory.appending(path: "photo.jpg").absoluteString
        
        let result = await setting.set(.wallpaper(.photo(photo)))
        
        #expect(result.isFailure)
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        #expect(setting.themePublisher.value == aurora)
        #expect(cache.savedDefaultThemes.isEmpty)
    }
    
    @Test
    func localPhotoIsShownWithoutAnUploadOrAWrite() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        
        try await setting.setLocalPhoto(photoUpload, dim: 0.2, alignX: 0.3, alignY: 0.7).get()
        
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        #expect(setting.content == aurora.contentJSON)
        let photo = try #require(setting.themePublisher.value.wallpaper.photo)
        let fileURL = try #require(URL(string: photo.url))
        #expect(fileURL.isFileURL)
        #expect(try Data(contentsOf: fileURL) == photoUpload.data)
        #expect(photo.width == 300)
        #expect(photo.height == 400)
        #expect(photo.dim == 0.2)
        #expect(photo.alignX == 0.3)
        #expect(photo.alignY == 0.7)
        #expect(setting.themePublisher.value.bubbles == aurora.bubbles)
        #expect(setting.showsLocalPhoto)
        
        let restarted = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        #expect(restarted.themePublisher.value == setting.themePublisher.value)
    }
    
    @Test
    func newLocalPhotoReplacesTheFileOfTheOldOne() async throws {
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let firstURL = try #require(setting.themePublisher.value.wallpaper.photo.flatMap { URL(string: $0.url) })
        
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let secondURL = try #require(setting.themePublisher.value.wallpaper.photo.flatMap { URL(string: $0.url) })
        
        #expect(firstURL != secondURL)
        #expect(!FileManager.default.fileExists(atPath: firstURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: secondURL.path(percentEncoded: false)))
    }
    
    @Test
    func bubbleChangeKeepsTheLocalPhoto() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let photo = setting.themePublisher.value.wallpaper
        
        try await setting.set(.bubbles(ChatBubblePair(.blue))).get()
        
        let written = #"{"bubble":"blue","kind":"preset","preset":"aurora","v":1}"#
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == written)
        #expect(setting.themePublisher.value == ChatTheme(wallpaper: photo, bubble: .blue))
        
        clientProxy.accountDataTypeReturnValue = .success(written)
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == ChatTheme(wallpaper: photo, bubble: .blue))
        #expect(localPhotoStore.load() != nil)
    }
    
    @Test
    func anotherDefaultFromAnotherDeviceDeletesTheLocalPhoto() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let fileURL = try #require(setting.themePublisher.value.wallpaper.photo.flatMap { URL(string: $0.url) })
        
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == dusk)
        #expect(localPhotoStore.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))
    }
    
    @Test
    func defaultRemovedOnAnotherDeviceDeletesTheLocalPhoto() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        
        clientProxy.accountDataTypeReturnValue = .success("{}")
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == .stock)
        #expect(localPhotoStore.load() == nil)
    }
    
    @Test
    func readBeforeTheFirstSyncKeepsTheLocalPhoto() async throws {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let photo = setting.themePublisher.value.wallpaper
        
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh()
        #expect(localPhotoStore.load() != nil)
        
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.themePublisher.value == ChatTheme(wallpaper: photo, bubbles: aurora.bubbles))
    }
    
    @Test
    func choosingAPresetDeletesTheLocalPhotoAndWritesAccountData() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        
        try await setting.set(.wallpaper(.preset(.mint))).get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"bubble":"green","kind":"preset","preset":"mint","v":1}"#)
        #expect(setting.themePublisher.value == ChatTheme(wallpaper: .preset(.mint), bubble: .green))
        #expect(localPhotoStore.load() == nil)
        #expect(!setting.showsLocalPhoto)
    }
    
    @Test
    func choosingTheSameWallpaperAsTheAccountDataStillDeletesTheLocalPhoto() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        
        try await setting.set(.wallpaper(.preset(.aurora))).get()
        
        #expect(setting.themePublisher.value == aurora)
        #expect(localPhotoStore.load() == nil)
    }
    
    @Test
    func localPhotoIsKeptHiddenUntilTheWriteReplacingItIsStored() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.set(.wallpaper(.preset(.aurora))) }
        await gate.waitForWriters(1)
        
        #expect(setting.themePublisher.value == aurora)
        #expect(!setting.showsLocalPhoto)
        #expect(localPhotoStore.load() != nil)
        
        gate.release()
        try await write.value.get()
        
        #expect(setting.themePublisher.value == aurora)
        #expect(localPhotoStore.load() == nil)
    }
    
    @Test
    func failedWriteKeepsTheLocalPhoto() async throws {
        clientProxy.accountDataTypeReturnValue = .success(aurora.contentJSON)
        await setting.refresh(afterSync: true)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let shown = setting.themePublisher.value
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        
        let result = await setting.set(.wallpaper(.preset(.mint)))
        
        #expect(result.isFailure)
        #expect(setting.themePublisher.value == shown)
        #expect(setting.showsLocalPhoto)
        #expect(localPhotoStore.load() != nil)
        
        clientProxy.setAccountDataTypeContentReturnValue = .success(())
        try await setting.set(.wallpaper(.preset(.mint))).get()
        #expect(localPhotoStore.load() == nil)
    }
    
    @Test
    func staleReadThatDrawsLikeThePendingWriteIsNotItsEcho() async throws {
        let unknownArtworkOverNight = #"{"art":"future-artwork","fallback_preset":"night","kind":"art","v":1}"#
        let night = #"{"kind":"preset","preset":"night","v":1}"#
        clientProxy.accountDataTypeReturnValue = .success(unknownArtworkOverNight)
        await setting.refresh(afterSync: true)
        try await setting.set(.wallpaper(.preset(.night))).get()
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == night)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        
        await setting.refresh(afterSync: true)
        
        #expect(setting.content == night)
        #expect(setting.showsLocalPhoto)
        #expect(localPhotoStore.load() != nil)
        
        try await setting.set(.bubbles(ChatBubblePair(.green))).get()
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"bubble":"green","kind":"preset","preset":"night","v":1}"#)
    }
    
    @Test
    func outdatedLocalPhotoIsDeletedWithoutAPhotoSavedSince() async throws {
        cache.defaultTheme = aurora.contentJSON
        setting = DefaultChatThemeSetting(clientProxy: clientProxy, cache: cache, localPhotoStore: localPhotoStore)
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        clientProxy.accountDataTypeReturnValue = .success(dusk.contentJSON)
        await setting.refresh()
        
        let newer = try localPhotoStore.save(jpeg: photoUpload.data,
                                             width: 300,
                                             height: 400,
                                             blurhash: nil,
                                             dim: 0,
                                             alignX: 0.5,
                                             alignY: 0.5,
                                             basis: ChatThemeContent.identity(dusk.contentJSON))
        await setting.refresh(afterSync: true)
        
        #expect(localPhotoStore.load() == newer)
        #expect(FileManager.default.fileExists(atPath: localPhotoStore.fileURL(for: newer).path(percentEncoded: false)))
    }
    
    @Test
    func uploadedDefaultPhotoStillShowsAndIsUntouched() async {
        let uploaded = ChatTheme(wallpaper: .photo(.mock), bubble: .teal)
        clientProxy.accountDataTypeReturnValue = .success(uploaded.contentJSON)
        
        await setting.refresh(afterSync: true)
        
        #expect(setting.themePublisher.value == ChatTheme(contentJSON: uploaded.contentJSON))
        #expect(setting.themePublisher.value.wallpaper.photo?.url == ChatBackground.Photo.mock.url)
        #expect(!setting.showsLocalPhoto)
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
    }
    
    @Test
    func signOutDeletesTheLocalPhoto() async throws {
        try await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5).get()
        let cacheDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        
        try SessionDirectories(dataDirectory: sessionDirectory, cacheDirectory: cacheDirectory).delete()
        
        #expect(localPhotoStore.load() == nil)
        let result = await setting.setLocalPhoto(photoUpload, dim: 0, alignX: 0.5, alignY: 0.5)
        #expect(result.isFailure)
        #expect(!FileManager.default.directoryExists(at: sessionDirectory))
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
