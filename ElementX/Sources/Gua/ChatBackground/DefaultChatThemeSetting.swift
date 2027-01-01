//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// The default photo is stored only on this device. Do not write it to account data.
@MainActor
final class DefaultChatThemeSetting {
    static let accountDataType = "global.gua.chat_theme"
    
    private let clientProxy: ClientProxyProtocol
    private let cache: ChatBackgroundCacheProtocol
    private let localPhotoStore: ChatBackgroundLocalPhotoStore
    private let echoTimeout: TimeInterval
    private let syncThrottle: DispatchQueue.SchedulerTimeType.Stride
    private let subject: CurrentValueSubject<ChatTheme, Never>
    
    private(set) var content: String?
    private var pendingContent: String?
    private var fallbackContent: String?
    private var echoDeadline: Date?
    private var latestRequest = 0
    private var writeTask: Task<Result<Void, ClientProxyError>, Never>?
    private var hasConfirmedWrite = false
    private var localPhoto: ChatBackgroundLocalPhoto?
    private var replacedLocalPhoto: ChatBackgroundLocalPhoto?
    
    private var isRefreshing = false
    private var needsRefresh = false
    private var hasSynced = false
    
    private var cancellables = Set<AnyCancellable>()
    
    var themePublisher: CurrentValuePublisher<ChatTheme, Never> {
        subject.asCurrentValuePublisher()
    }
    
    var showsLocalPhoto: Bool {
        Self.shownLocalPhoto(currentLocalPhoto, content: content) != nil
    }
    
    private var currentLocalPhoto: ChatBackgroundLocalPhoto? {
        localPhoto == replacedLocalPhoto ? nil : localPhoto
    }
    
    init(clientProxy: ClientProxyProtocol,
         cache: ChatBackgroundCacheProtocol,
         localPhotoStore: ChatBackgroundLocalPhotoStore,
         echoTimeout: TimeInterval = 30,
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        self.clientProxy = clientProxy
        self.cache = cache
        self.localPhotoStore = localPhotoStore
        self.echoTimeout = echoTimeout
        self.syncThrottle = syncThrottle
        
        let cachedContent = cache.loadDefaultTheme()
        let localPhoto = localPhotoStore.load()
        content = cachedContent
        fallbackContent = cachedContent
        self.localPhoto = localPhoto
        subject = CurrentValueSubject(Self.theme(content: cachedContent, localPhoto: localPhoto, store: localPhotoStore))
    }
    
    /// Re-reads the store after each sync because the SDK does not support observing custom account data.
    func start() {
        clientProxy.actionsPublisher
            .filter(\.isSyncUpdate)
            .map { _ in true }
            .prepend(false)
            .throttle(for: syncThrottle, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] afterSync in
                Task { await self?.refresh(afterSync: afterSync) }
            }
            .store(in: &cancellables)
    }
    
    func set(_ edit: ChatThemeEdit) async -> Result<Void, ClientProxyError> {
        let newContent = edit.content(applyingTo: content, target: .accountData)
        guard ChatThemeContent.hasOnlyUploadedPhoto(newContent) else {
            MXLog.error("Refusing to store the default chat theme: the photo has not been uploaded")
            return .failure(.invalidMedia)
        }
        
        if !edit.keepsWallpaper, let localPhoto {
            replacedLocalPhoto = localPhoto
        }
        if pendingContent == nil {
            fallbackContent = content
        }
        pendingContent = newContent
        echoDeadline = nil
        latestRequest += 1
        apply(newContent)
        
        let request = latestRequest
        // Superseded writes are skipped without deleting the photo they replaced. This write must delete it instead.
        let replacedPhoto = replacedLocalPhoto
        let previousWrite = writeTask
        let task = Task { [weak self] () -> Result<Void, ClientProxyError> in
            _ = await previousWrite?.value
            guard let self else { return .success(()) }
            return await write(newContent, request: request, replacing: replacedPhoto)
        }
        writeTask = task
        
        let result = await task.value
        if writeTask == task {
            writeTask = nil
        }
        return result
    }
    
    func setLocalPhoto(_ upload: ChatBackgroundPhotoUpload, dim: Double, alignX: Double, alignY: Double) async -> Result<Void, ChatBackgroundLocalPhotoError> {
        let store = localPhotoStore
        let basis = ChatThemeContent.identity(content)
        let saved = await Task.detached(priority: .userInitiated) {
            Result {
                try store.save(jpeg: upload.data,
                               width: upload.width,
                               height: upload.height,
                               blurhash: upload.blurhash,
                               dim: dim,
                               alignX: alignX,
                               alignY: alignY,
                               basis: basis)
            }
        }.value
        
        switch saved {
        case .success(let photo):
            localPhoto = photo
            publish()
            return .success(())
        case .failure(let error):
            MXLog.error("Failed storing the default chat photo: \(error)")
            return .failure(.failedStoring)
        }
    }
    
    func refresh(afterSync: Bool = false) async {
        hasSynced = hasSynced || afterSync
        guard !isRefreshing else {
            needsRefresh = true
            return
        }
        
        isRefreshing = true
        repeat {
            needsRefresh = false
            await applyStoredTheme()
        } while needsRefresh
        isRefreshing = false
    }
    
    private func write(_ content: String, request: Int, replacing replacedPhoto: ChatBackgroundLocalPhoto?) async -> Result<Void, ClientProxyError> {
        guard request == latestRequest else { return .success(()) }
        
        let result = await clientProxy.setAccountData(type: Self.accountDataType, content: content)
        if case .success = result {
            fallbackContent = content
            hasConfirmedWrite = true
            if let replacedPhoto {
                deleteLocalPhoto(replacedPhoto)
            }
        }
        guard request == latestRequest else { return result }
        
        switch result {
        case .success:
            echoDeadline = Date.now.addingTimeInterval(echoTimeout)
        case .failure(let error):
            MXLog.error("Failed storing the default chat theme: \(error)")
            pendingContent = nil
            replacedLocalPhoto = nil
            apply(fallbackContent)
        }
        return result
    }
    
    private func applyStoredTheme() async {
        // Capture before suspending. A sync that completes during the read triggers another refresh.
        let canClear = hasSynced
        guard case .success(let storedContent) = await clientProxy.accountData(type: Self.accountDataType) else { return }
        
        if let pendingContent {
            let isEcho = ChatThemeContent.isSame(storedContent, as: pendingContent)
            guard writeTask == nil, let echoDeadline, isEcho || echoDeadline <= Date.now else { return }
            self.pendingContent = nil
            self.echoDeadline = nil
        }
        
        if let storedContent {
            // Before the first sync the store can contain an outdated default.
            if canClear {
                deleteLocalPhoto(unlessBasis: ChatThemeContent.identity(storedContent))
            }
            fallbackContent = storedContent
            apply(storedContent)
        } else if !hasConfirmedWrite, canClear {
            // Before the first sync, missing content can mean that account data has not been received yet.
            deleteLocalPhoto(unlessBasis: ChatThemeContent.noWallpaperIdentity)
            fallbackContent = nil
            apply(nil)
        }
    }
    
    private func apply(_ content: String?) {
        if content != self.content {
            self.content = content
            cache.saveDefaultTheme(content ?? ChatBackground.removedContent)
        }
        publish()
    }
    
    private func publish() {
        let theme = Self.theme(content: content, localPhoto: currentLocalPhoto, store: localPhotoStore)
        if theme != subject.value {
            subject.send(theme)
        }
    }
    
    private func deleteLocalPhoto(unlessBasis identity: String) {
        guard let localPhoto, localPhoto.basis != identity else { return }
        deleteLocalPhoto(localPhoto)
    }
    
    private func deleteLocalPhoto(_ photo: ChatBackgroundLocalPhoto) {
        if replacedLocalPhoto == photo {
            replacedLocalPhoto = nil
        }
        guard localPhoto == photo else { return }
        localPhoto = nil
        localPhotoStore.delete(photo)
    }
    
    private static func shownLocalPhoto(_ localPhoto: ChatBackgroundLocalPhoto?, content: String?) -> ChatBackgroundLocalPhoto? {
        guard let localPhoto, localPhoto.basis == ChatThemeContent.identity(content) else { return nil }
        return localPhoto
    }
    
    private static func theme(content: String?, localPhoto: ChatBackgroundLocalPhoto?, store: ChatBackgroundLocalPhotoStore) -> ChatTheme {
        let theme = ChatTheme(contentJSON: content)
        guard let localPhoto = shownLocalPhoto(localPhoto, content: content) else { return theme }
        return ChatTheme(wallpaper: store.wallpaper(for: localPhoto), bubbles: theme.bubbles)
    }
}
