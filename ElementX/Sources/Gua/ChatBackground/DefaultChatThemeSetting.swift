//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

@MainActor
final class DefaultChatThemeSetting {
    static let accountDataType = "global.gua.chat_theme"
    
    private let clientProxy: ClientProxyProtocol
    private let cache: ChatBackgroundCacheProtocol
    private let echoTimeout: TimeInterval
    private let syncThrottle: DispatchQueue.SchedulerTimeType.Stride
    private let subject: CurrentValueSubject<ChatTheme, Never>
    
    private var pendingTheme: ChatTheme?
    private var fallbackTheme: ChatTheme
    private var echoDeadline: Date?
    private var latestRequest = 0
    private var writeTask: Task<Result<Void, ClientProxyError>, Never>?
    private var hasConfirmedWrite = false
    
    private var isRefreshing = false
    private var needsRefresh = false
    private var hasSynced = false
    
    private var cancellables = Set<AnyCancellable>()
    
    var themePublisher: CurrentValuePublisher<ChatTheme, Never> {
        subject.asCurrentValuePublisher()
    }
    
    init(clientProxy: ClientProxyProtocol,
         cache: ChatBackgroundCacheProtocol,
         echoTimeout: TimeInterval = 30,
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        self.clientProxy = clientProxy
        self.cache = cache
        self.echoTimeout = echoTimeout
        self.syncThrottle = syncThrottle
        
        let cachedTheme = ChatTheme(contentJSON: cache.loadDefaultTheme())
        subject = CurrentValueSubject(cachedTheme)
        fallbackTheme = cachedTheme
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
    
    func set(_ theme: ChatTheme) async -> Result<Void, ClientProxyError> {
        // Encoding rounds the photo's dim and alignment. Apply the same rounding because `pendingTheme` is compared with the stored theme.
        let theme = ChatTheme(contentJSON: theme.contentJSON)
        if pendingTheme == nil {
            fallbackTheme = subject.value
        }
        pendingTheme = theme
        echoDeadline = nil
        latestRequest += 1
        apply(theme)
        
        let request = latestRequest
        let previousWrite = writeTask
        let task = Task { [weak self] () -> Result<Void, ClientProxyError> in
            _ = await previousWrite?.value
            guard let self else { return .success(()) }
            return await write(theme, request: request)
        }
        writeTask = task
        
        let result = await task.value
        if writeTask == task {
            writeTask = nil
        }
        return result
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
    
    private func write(_ theme: ChatTheme, request: Int) async -> Result<Void, ClientProxyError> {
        guard request == latestRequest else { return .success(()) }
        
        let result = await clientProxy.setAccountData(type: Self.accountDataType, content: theme.contentJSON)
        if case .success = result {
            fallbackTheme = theme
            hasConfirmedWrite = true
        }
        guard request == latestRequest else { return result }
        
        switch result {
        case .success:
            echoDeadline = Date.now.addingTimeInterval(echoTimeout)
        case .failure(let error):
            MXLog.error("Failed storing the default chat theme: \(error)")
            pendingTheme = nil
            apply(fallbackTheme)
        }
        return result
    }
    
    private func applyStoredTheme() async {
        // Capture before suspending. A sync that completes during the read triggers another refresh.
        let canClear = hasSynced
        guard case .success(let content) = await clientProxy.accountData(type: Self.accountDataType) else { return }
        let storedTheme = content.map(ChatTheme.init(contentJSON:))
        
        if let pendingTheme {
            guard writeTask == nil, let echoDeadline, storedTheme == pendingTheme || echoDeadline <= Date.now else { return }
            self.pendingTheme = nil
            self.echoDeadline = nil
        }
        
        if let storedTheme {
            fallbackTheme = storedTheme
            apply(storedTheme)
        } else if !hasConfirmedWrite, canClear {
            // Before the first sync, missing content can mean that account data has not been received yet.
            fallbackTheme = .stock
            apply(.stock)
        }
    }
    
    private func apply(_ theme: ChatTheme) {
        guard theme != subject.value else { return }
        subject.send(theme)
        cache.saveDefaultTheme(theme.contentJSON)
    }
}
