//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
final class StickerLibrarySettingTests {
    private let cat = StickerImage(url: "mxc://gua.global/cat", body: "Cat", info: StickerImageInfo(width: 256, height: 256, mimetype: "image/png", size: 1000))
    private let dog = StickerImage(url: "mxc://gua.global/dog", body: "Dog", info: nil)
    private let bird = StickerImage(url: "mxc://gua.global/bird", body: "Bird", info: nil)
    private let now = Date(timeIntervalSince1970: 1_762_905_600)
    
    private var clientProxy: ClientProxyMock!
    private var cache: InMemoryAccountDataCache!
    private var setting: StickerLibrarySetting!
    private var expectedWrites = 0
    
    init() {
        clientProxy = ClientProxyMock(.init())
        cache = InMemoryAccountDataCache()
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
    }
    
    @Test
    func cachedLibraryIsShownBeforeTheStoreIsRead() {
        cache.contents[StickerLibrary.accountDataType] = library(favourites: [cat]).contentJSON
        
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
        
        #expect(setting.libraryPublisher.value.favourites == [cat])
        #expect(!clientProxy.accountDataTypeCalled)
    }
    
    @Test
    func storedLibraryIsReadAndCached() async {
        let stored = library(favourites: [dog])
        clientProxy.accountDataTypeReturnValue = .success(stored.contentJSON)
        
        await setting.refresh()
        
        #expect(clientProxy.accountDataTypeReceivedType == "global.gua.stickers")
        #expect(setting.libraryPublisher.value.favourites == [dog])
        #expect(cache.contents[StickerLibrary.accountDataType] == stored.contentJSON)
    }
    
    @Test
    func nothingStoredOnlyClearsTheCachedLibraryAfterASync() async {
        cache.contents[StickerLibrary.accountDataType] = library(favourites: [cat]).contentJSON
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
        clientProxy.accountDataTypeReturnValue = .success(nil)
        
        await setting.refresh()
        #expect(setting.libraryPublisher.value.favourites == [cat])
        
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func addingShowsTheStickerBeforeTheServerAnswers() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.add(cat, now: now) }
        try await waitForWrite(in: gate)
        
        #expect(setting.libraryPublisher.value.images.map(\.image.url) == [cat.url])
        let content = try #require(JSONValue(jsonString: clientProxy.setAccountDataTypeContentReceivedArguments?.content))
        #expect(content.objectValue?["images"]?.objectValue?["smhv8h6o0"]?.objectValue?[StickerImage.addedKey] == .int(1_762_905_600_000))
        
        gate.release()
        let item = try await write.value.get()
        #expect(item.shortcode == "smhv8h6o0")
    }
    
    @Test
    func addingPastTheLimitIsRefusedWithoutAWrite() async {
        var full = StickerLibrary(contentJSON: nil)
        for index in 0..<StickerLibrary.maxImages {
            _ = try? full.add(StickerImage(url: "mxc://gua.global/\(index)", body: nil, info: nil), now: Int64(index))
        }
        cache.contents[StickerLibrary.accountDataType] = full.contentJSON
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
        
        let result = await setting.add(cat, now: now)
        
        guard case .failure(.limitReached) = result else {
            Issue.record("Expected the limit, got \(result)")
            return
        }
        #expect(!clientProxy.setAccountDataTypeContentCalled)
    }
    
    @Test
    func failedWritePutsThePreviousLibraryBack() async {
        cache.contents[StickerLibrary.accountDataType] = library(favourites: [dog]).contentJSON
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache)
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        
        let result = await setting.favourite(cat)
        
        guard case .failure(.writeFailed) = result else {
            Issue.record("Expected a failed write, got \(result)")
            return
        }
        #expect(setting.libraryPublisher.value.favourites == [dog])
        #expect(cache.contents[StickerLibrary.accountDataType] == library(favourites: [dog]).contentJSON)
    }
    
    @Test
    func staleReadsDoNotUndoAWriteUntilItsEchoArrives() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [cat])
        
        gate.release()
        _ = await write.value
        
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [cat])
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [cat]).contentJSON)
        await setting.refresh(afterSync: true)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog, cat]).contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
    }
    
    @Test
    func newerLibraryFromAnotherDeviceWinsOnceTheEchoTimesOut() async {
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, echoTimeout: 0)
        
        _ = await setting.favourite(cat)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        await setting.refresh(afterSync: true)
        
        #expect(setting.libraryPublisher.value.favourites == [dog])
    }
    
    @Test
    func anEditWithoutASyncSinceTheLastWriteBuildsOnThatWrite() async {
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, echoTimeout: 0)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        await setting.refresh(afterSync: true)
        
        _ = await setting.favourite(cat)
        _ = await setting.favourite(dog)
        
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
    }
    
    @Test
    func aFailedEditKeepsTheEditSavedJustBeforeIt() async {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        _ = await setting.favourite(cat)
        clientProxy.setAccountDataTypeContentReturnValue = .failure(.forbiddenAccess)
        _ = await setting.favourite(dog)
        clientProxy.setAccountDataTypeContentReturnValue = .success(())
        
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [cat])
        
        _ = await setting.favourite(dog)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [dog, cat]).contentJSON)
    }
    
    @Test
    func aQueuedEditThatSucceedsIsStoredWhenTheNextOneFails() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        
        let first = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        let second = Task { await setting.favourite(dog) }
        try await waitUntil { self.setting.libraryPublisher.value.favourites == [dog, cat] }
        let third = Task { await setting.favourite(bird) }
        try await waitUntil { self.setting.libraryPublisher.value.favourites == [bird, dog, cat] }
        
        gate.release()
        try await first.value.get()
        try await waitForWrite(in: gate)
        gate.release()
        try await second.value.get()
        try await waitForWrite(in: gate)
        gate.release(.failure(.forbiddenAccess))
        _ = await third.value
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
        
        let retry = Task { await setting.favourite(bird) }
        try await waitForWrite(in: gate)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [bird, dog, cat]).contentJSON)
        gate.release()
        try await retry.value.get()
    }
    
    @Test
    func anEditThatFailsWhileAnotherIsQueuedDoesNotHideThem() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let first = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        let second = Task { await setting.favourite(dog) }
        try await waitUntil { self.setting.libraryPublisher.value.favourites == [dog, cat] }
        
        gate.release(.failure(.forbiddenAccess))
        guard case .failure(.writeFailed) = await first.value else {
            Issue.record("Expected the first edit to fail")
            return
        }
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
        try await waitForWrite(in: gate)
        gate.release()
        try await second.value.get()
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
    }
    
    @Test
    func aFailedEditShowsWhatAnotherDeviceStoredMeanwhile() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        await setting.refresh(afterSync: true)
        gate.release(.failure(.forbiddenAccess))
        _ = await write.value
        
        #expect(setting.libraryPublisher.value.favourites == [dog])
    }
    
    @Test
    func anEchoThatArrivesBeforeTheServerAnswersStillCounts() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let write = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [cat]).contentJSON)
        await setting.refresh(afterSync: true)
        gate.release()
        _ = await write.value
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog, cat]).contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [dog, cat])
    }
    
    @Test
    func theLateEchoOfAnUndoneEditDoesNotBringItBack() async {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        _ = await setting.favourite(cat)
        _ = await setting.unfavourite(url: cat.url)
        await setting.refresh(afterSync: true)
        await setting.refresh(afterSync: true)
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [cat, dog]).contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [dog])
        
        _ = await setting.favourite(bird)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [bird, dog]).contentJSON)
    }
    
    @Test
    func anUndoneEditStaysUndoneWhenAnotherDeviceHadStoredTheSameLibraryBefore() async {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        _ = await setting.favourite(cat)
        clientProxy.accountDataTypeReturnValue = .success(#"{"favourites":[],"v":1}"#)
        _ = await setting.unfavourite(url: cat.url)
        _ = await setting.unfavourite(url: dog.url)
        await setting.refresh(afterSync: true)
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [cat, dog]).contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func aRestartedSyncAcceptsALibraryOtherThanTheUnechoedEdit() async throws {
        let isSynced = CurrentValueSubject<Bool, Never>(true)
        let syncUpdates = PassthroughSubject<ClientProxyAction, Never>()
        clientProxy.isRoomListSyncedPublisher = isSynced.asCurrentValuePublisher()
        clientProxy.actionsPublisher = syncUpdates.eraseToAnyPublisher()
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, syncThrottle: .milliseconds(10))
        setting.start()
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        _ = await setting.favourite(cat)
        syncUpdates.send(.receivedSyncUpdate)
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 3 }
        #expect(setting.libraryPublisher.value.favourites == [cat])
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        isSynced.send(false)
        isSynced.send(true)
        syncUpdates.send(.receivedSyncUpdate)
        try await waitUntil { self.setting.libraryPublisher.value.favourites == [dog] }
    }
    
    @Test
    func undoingAnEditOnAnotherDeviceIsAcceptedOnceTheStoreHasCaughtUp() async {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        _ = await setting.favourite(dog)
        _ = await setting.favourite(cat)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [cat, dog]).contentJSON)
        await setting.refresh(afterSync: true)
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        await setting.refresh(afterSync: true)
        #expect(setting.libraryPublisher.value.favourites == [dog])
        
        _ = await setting.favourite(bird)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [bird, dog]).contentJSON)
    }
    
    @Test
    func anEditReadsTheStoreAgainWhenAWriteFailedAfterItsReadWasOvertaken() async throws {
        let gate = AccountDataWriteGate()
        let readGate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        let first = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        
        let stored = library(favourites: [dog]).contentJSON
        clientProxy.accountDataTypeClosure = { _ in
            _ = await readGate.write()
            return .success(stored)
        }
        let second = Task { await setting.favourite(bird) }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 2 }
        await readGate.waitForWriters(1)
        clientProxy.accountDataTypeClosure = nil
        clientProxy.accountDataTypeReturnValue = .success(stored)
        await setting.refresh(afterSync: true)
        
        // Keeps the read that follows the failed write from finishing before the second edit's own read.
        clientProxy.accountDataTypeClosure = { _ in
            try? await Task.sleep(for: .milliseconds(50))
            return .success(stored)
        }
        gate.release(.failure(.forbiddenAccess))
        try await waitUntil { self.setting.libraryPublisher.value.favourites.isEmpty }
        readGate.release()
        _ = await first.value
        
        try await waitForWrite(in: gate)
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [bird, dog]).contentJSON)
        gate.release()
        try await second.value.get()
    }
    
    @Test
    func aSlowReadDoesNotReplaceANewerOne() async throws {
        let readGate = AccountDataWriteGate()
        let empty = library(favourites: []).contentJSON
        clientProxy.accountDataTypeClosure = { _ in
            _ = await readGate.write()
            return .success(empty)
        }
        let edit = Task { await setting.favourite(cat) }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        await readGate.waitForWriters(1)
        
        clientProxy.accountDataTypeClosure = nil
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        await setting.refresh(afterSync: true)
        readGate.release()
        _ = await edit.value
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [cat, dog]).contentJSON)
    }
    
    @Test
    func aSyncDeliveredLateCountsFromWhenItFinished() async throws {
        let syncUpdates = PassthroughSubject<ClientProxyAction, Never>()
        clientProxy.actionsPublisher = syncUpdates.eraseToAnyPublisher()
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, echoTimeout: 1, syncThrottle: .seconds(2))
        setting.start()
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        _ = await setting.favourite(cat)
        let reads = clientProxy.accountDataTypeCallsCount
        
        // Sent before the echo is overdue, and held by the throttle until after that.
        syncUpdates.send(.receivedSyncUpdate)
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount > reads }
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(setting.libraryPublisher.value.favourites == [cat])
    }
    
    @Test
    func anEditReleasedByASyncCountsThatSync() async throws {
        let isSynced = CurrentValueSubject<Bool, Never>(true)
        let syncUpdates = PassthroughSubject<ClientProxyAction, Never>()
        clientProxy.isRoomListSyncedPublisher = isSynced.asCurrentValuePublisher()
        clientProxy.actionsPublisher = syncUpdates.eraseToAnyPublisher()
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, echoTimeout: 0.1, syncThrottle: .seconds(60))
        setting.start()
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        _ = await setting.favourite(cat)
        
        // Another device replaced the write before this one saw it stored, and the throttle still holds the sync.
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        isSynced.send(false)
        let edit = Task { await setting.favourite(bird) }
        try await Task.sleep(for: .milliseconds(200))
        isSynced.send(true)
        syncUpdates.send(.receivedSyncUpdate)
        try await edit.value.get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [bird, dog]).contentJSON)
    }
    
    @Test
    func aStickerAnotherDeviceAlreadySavedIsNotAddedAgain() async throws {
        var stored = StickerLibrary(contentJSON: nil)
        let saved = try stored.add(cat, now: 1)
        clientProxy.accountDataTypeReturnValue = .success(stored.contentJSON)
        #expect(setting.libraryPublisher.value.images.isEmpty)
        
        let item = try await setting.add(cat, now: now).get()
        
        #expect(item.shortcode == saved.shortcode)
        #expect(setting.libraryPublisher.value.images.count == 1)
        #expect(!clientProxy.setAccountDataTypeContentCalled)
    }
    
    @Test
    func tappingSaveTwiceAddsOneSticker() async {
        let first = Task { await setting.add(cat, now: now) }
        let second = Task { await setting.add(cat, now: now) }
        _ = await first.value
        _ = await second.value
        
        #expect(setting.libraryPublisher.value.images.map(\.image.url) == [cat.url])
        #expect(clientProxy.setAccountDataTypeContentCallsCount == 1)
    }
    
    @Test
    func savingAStickerAgainTriesAgainWhenTheSaveItReliedOnFails() async throws {
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        let first = Task { await setting.add(cat, now: now) }
        try await waitForWrite(in: gate)
        let second = Task { await setting.add(cat, now: now) }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 2 }
        try await Task.sleep(for: .milliseconds(50))
        
        gate.release(.failure(.forbiddenAccess))
        try await waitForWrite(in: gate)
        gate.release(.failure(.forbiddenAccess))
        
        for save in [first, second] {
            guard case .failure(.writeFailed(.forbiddenAccess)) = await save.value else {
                Issue.record("Expected both saves to fail")
                return
            }
        }
        #expect(setting.libraryPublisher.value.images.isEmpty)
    }
    
    @Test
    func savingAStickerAgainWaitsForASyncWhenTheConnectionWasLostMeanwhile() async throws {
        let isSynced = CurrentValueSubject<Bool, Never>(true)
        clientProxy.isRoomListSyncedPublisher = isSynced.asCurrentValuePublisher()
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, syncTimeout: .milliseconds(50))
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        let first = Task { await setting.add(cat, now: now) }
        try await waitForWrite(in: gate)
        let second = Task { await setting.add(cat, now: now) }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 2 }
        try await Task.sleep(for: .milliseconds(50))
        
        isSynced.send(false)
        gate.release(.failure(.forbiddenAccess))
        _ = await first.value
        
        guard case .failure(.writeFailed(.notSynced)) = await second.value else {
            Issue.record("Expected the second save to be refused")
            return
        }
        #expect(clientProxy.setAccountDataTypeContentCallsCount == 1)
    }
    
    @Test
    func anEditKeepsWhatAnotherDeviceStoredSinceTheLastRefresh() async {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        await setting.refresh(afterSync: true)
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        
        _ = await setting.favourite(cat)
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [cat, dog]).contentJSON)
    }
    
    @Test
    func anEditWaitsForASyncThenKeepsWhatAnotherDeviceStored() async throws {
        let isSynced = CurrentValueSubject<Bool, Never>(false)
        clientProxy.isRoomListSyncedPublisher = isSynced.asCurrentValuePublisher()
        
        let edit = Task { await setting.favourite(cat) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        isSynced.send(true)
        try await edit.value.get()
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [cat, dog]).contentJSON)
    }
    
    /// Nothing says which waiting edit resumes first, so either one gets the chance to overtake the other.
    @Test(arguments: [0, 50])
    func editsThatWaitedForTheSameSyncAreAppliedInTheOrderTheyWereMade(firstReadDelay: Int) async throws {
        let isSynced = CurrentValueSubject<Bool, Never>(false)
        clientProxy.isRoomListSyncedPublisher = isSynced.asCurrentValuePublisher()
        var stored = StickerLibrary(contentJSON: nil)
        let saved = try stored.add(cat, now: 1)
        let content = stored.contentJSON
        var reads = 0
        clientProxy.accountDataTypeClosure = { _ in
            reads += 1
            if reads == 1 {
                try? await Task.sleep(for: .milliseconds(firstReadDelay))
            }
            return .success(content)
        }
        
        let favourite = Task { await setting.favourite(cat) }
        let delete = Task { await setting.delete(shortcode: saved.shortcode) }
        try await Task.sleep(for: .milliseconds(50))
        isSynced.send(true)
        try await favourite.value.get()
        try await delete.value.get()
        
        #expect(clientProxy.setAccountDataTypeContentCallsCount == 2)
        #expect(setting.libraryPublisher.value.images.isEmpty)
        #expect(setting.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func anEditIsRefusedWhenNoSyncArrives() async {
        clientProxy.isRoomListSyncedPublisher = .init(false)
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, syncTimeout: .milliseconds(50))
        
        guard case .failure(.writeFailed(.notSynced)) = await setting.favourite(cat) else {
            Issue.record("Expected the edit to be refused")
            return
        }
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        #expect(setting.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func anEditIsRefusedWhenTheStoredLibraryCannotBeRead() async {
        clientProxy.accountDataTypeReturnValue = .failure(.forbiddenAccess)
        
        let result = await setting.add(cat, now: now)
        
        guard case .failure(.writeFailed) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        #expect(setting.libraryPublisher.value.images.isEmpty)
    }
    
    @Test
    func turningStickersOnDuringASessionKeepsTheStoredLibrary() async throws {
        let appSettings = AppSettings.volatile()
        appSettings.guaStickersAndGifsEnabled = false
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: [dog]).contentJSON)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let stickersAndGifs = StickersAndGifs(clientProxy: clientProxy,
                                              appSettings: appSettings,
                                              sessionDirectories: SessionDirectories(dataDirectory: directory.appending(path: "data"),
                                                                                     cacheDirectory: directory.appending(path: "cache")))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!clientProxy.accountDataTypeCalled)
        
        appSettings.guaStickersAndGifsEnabled = true
        _ = try await stickersAndGifs.library.add(cat, now: now).get()
        
        #expect(stickersAndGifs.library.libraryPublisher.value.favourites == [dog])
        #expect(stickersAndGifs.library.libraryPublisher.value.images.map(\.image.url) == [cat.url])
    }
    
    @Test
    func operationsBuildOnTheOptimisticLibrary() async throws {
        clientProxy.accountDataTypeReturnValue = .success(library(favourites: []).contentJSON)
        let gate = AccountDataWriteGate()
        clientProxy.setAccountDataTypeContentClosure = { _, _ in await gate.write() }
        
        let first = Task { await setting.favourite(cat) }
        try await waitForWrite(in: gate)
        let second = Task { await setting.favourite(dog) }
        try await waitUntil { self.setting.libraryPublisher.value.favourites == [dog, cat] }
        
        gate.release()
        try await waitForWrite(in: gate)
        gate.release()
        _ = await first.value
        _ = await second.value
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == library(favourites: [dog, cat]).contentJSON)
    }
    
    @Test
    func deleteAlsoUnfavourites() async throws {
        let added = try await setting.add(cat, now: now).get()
        _ = await setting.favourite(cat)
        
        _ = await setting.delete(shortcode: added.shortcode)
        
        #expect(setting.libraryPublisher.value.images.isEmpty)
        #expect(setting.libraryPublisher.value.favourites.isEmpty)
    }
    
    @Test
    func storeIsReadAtStartThenAtMostOncePerSyncInterval() async throws {
        let syncUpdates = PassthroughSubject<ClientProxyAction, Never>()
        clientProxy.actionsPublisher = syncUpdates.eraseToAnyPublisher()
        setting = StickerLibrarySetting(clientProxy: clientProxy, cache: cache, syncThrottle: .milliseconds(500))
        
        setting.start()
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount == 1 }
        
        for _ in 0..<10 {
            syncUpdates.send(.receivedSyncUpdate)
            syncUpdates.send(.receivedAuthError(isSoftLogout: true))
        }
        try await waitUntil { self.clientProxy.accountDataTypeCallsCount >= 2 }
        
        try await Task.sleep(for: .milliseconds(600))
        #expect(clientProxy.accountDataTypeCallsCount == 2)
    }
    
    @Test
    func gifFavouritesAreWrittenNewestFirst() async throws {
        let setting = GifFavouritesSetting(clientProxy: clientProxy, cache: cache)
        
        try await setting.favourite(id: "hello-1", provider: "klipy").get()
        try await setting.favourite(id: "wave-2", provider: "klipy").get()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.type == "global.gua.gifs")
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"favourites":[{"id":"wave-2","p":"klipy"},{"id":"hello-1","p":"klipy"}],"v":1}"#)
        #expect(setting.favouritesPublisher.value.ids(provider: "klipy") == ["wave-2", "hello-1"])
    }
    
    @Test
    func gifFavouritesKeepWhatAnotherDeviceStored() async throws {
        let setting = GifFavouritesSetting(clientProxy: clientProxy, cache: cache)
        clientProxy.accountDataTypeReturnValue = .success(#"{"favourites":[{"id":"hello-1","p":"klipy"}],"v":1}"#)
        
        try await setting.favourite(id: "wave-2", provider: "klipy").get()
        
        #expect(setting.favouritesPublisher.value.ids(provider: "klipy") == ["wave-2", "hello-1"])
    }
    
    @Test
    func aFavouriteOfAnUnknownProviderSurvivesAnEdit() async throws {
        let setting = GifFavouritesSetting(clientProxy: clientProxy, cache: cache)
        clientProxy.accountDataTypeReturnValue = .success(#"{"favourites":[{"extra":{"a":[1]},"id":"x-1","p":"another"},{"id":"hello-1","p":"klipy"}],"v":1}"#)
        
        try await setting.favourite(id: "wave-2", provider: "klipy").get()
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content
            == #"{"favourites":[{"id":"wave-2","p":"klipy"},{"extra":{"a":[1]},"id":"x-1","p":"another"},{"id":"hello-1","p":"klipy"}],"v":1}"#)
        
        try await setting.unfavourite(id: "wave-2", provider: "klipy").get()
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content
            == #"{"favourites":[{"extra":{"a":[1]},"id":"x-1","p":"another"},{"id":"hello-1","p":"klipy"}],"v":1}"#)
    }
    
    @Test
    func eachProviderKeepsFiftyFavourites() {
        var favourites = GifFavourites(contentJSON: nil)
        for index in 0..<GifFavourites.maxFavourites {
            favourites.favourite(id: "a\(index)", provider: "another")
        }
        for index in 0...GifFavourites.maxFavourites {
            favourites.favourite(id: "k\(index)", provider: "klipy")
        }
        
        #expect(favourites.ids(provider: "another").count == 50)
        #expect(favourites.ids(provider: "klipy").count == 50)
        #expect(favourites.ids(provider: "klipy").first == "k50")
        #expect(favourites.ids(provider: "klipy").last == "k1")
    }
    
    private func library(favourites: [StickerImage]) -> StickerLibrary {
        var library = StickerLibrary(contentJSON: nil)
        for image in favourites.reversed() {
            library.favourite(image)
        }
        return library
    }
    
    private func waitForWrite(in gate: AccountDataWriteGate, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        expectedWrites += 1
        try await waitUntil { self.clientProxy.setAccountDataTypeContentCallsCount == self.expectedWrites }
        await gate.waitForWriters(1, sourceLocation: sourceLocation)
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

final class InMemoryAccountDataCache: AccountDataCacheProtocol {
    var contents: [String: String] = [:]
    
    func load(type: String) -> String? {
        contents[type]
    }
    
    func save(_ contentJSON: String, type: String) {
        contents[type] = contentJSON
    }
}
