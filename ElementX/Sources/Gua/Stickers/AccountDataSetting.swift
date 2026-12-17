//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

/// A value synced through global account data: shown at once from the session's cache, written optimistically with
/// rollback, and read from the store after syncs, as the SDK can't observe custom account data.
final class AccountDataSetting<Value: Equatable & Sendable> {
    let accountDataType: String
    
    private let clientProxy: ClientProxyProtocol
    private let cache: AccountDataCacheProtocol
    private let decode: (String?) -> Value
    private let encode: (Value) -> String
    private let echoTimeout: TimeInterval
    private let syncThrottle: DispatchQueue.SchedulerTimeType.Stride
    private let subject: CurrentValueSubject<Value, Never>
    
    private var fallbackValue: Value
    /// The values the server accepted, oldest first, until the store has caught up with them. A later write that fails must not clear them.
    private var recentWrites: [Value] = []
    private var isNewestWriteEchoed = false
    private var echoDeadline = Date.distantPast
    private var latestRequest = 0
    private var writeTask: Task<Result<Void, ClientProxyError>, Never>?
    private var hasConfirmedWrite = false
    
    private var readCount = 0
    private var latestRead = 0
    private var hasSkippedRead = false
    private var isRefreshing = false
    private var needsRefresh = false
    private var lastSync: Date?
    private var isStarted = false
    
    private var cancellables = Set<AnyCancellable>()
    
    var valuePublisher: CurrentValuePublisher<Value, Never> {
        subject.asCurrentValuePublisher()
    }
    
    init(accountDataType: String,
         clientProxy: ClientProxyProtocol,
         cache: AccountDataCacheProtocol,
         decode: @escaping (String?) -> Value,
         encode: @escaping (Value) -> String,
         echoTimeout: TimeInterval = 30,
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        self.accountDataType = accountDataType
        self.clientProxy = clientProxy
        self.cache = cache
        self.decode = decode
        self.encode = encode
        self.echoTimeout = echoTimeout
        self.syncThrottle = syncThrottle
        
        let cachedValue = decode(cache.load(type: accountDataType))
        subject = CurrentValueSubject(cachedValue)
        fallbackValue = cachedValue
    }
    
    func start() {
        guard !isStarted else { return }
        isStarted = true
        
        clientProxy.actionsPublisher
            .filter(\.isSyncUpdate)
            // Before the throttle, which can deliver a sync much later when the app is suspended.
            .map { _ in Date?.some(.now) }
            .prepend(nil)
            .throttle(for: syncThrottle, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] syncDate in
                Task { await self?.refresh(syncDate: syncDate) }
            }
            .store(in: &cancellables)
    }
    
    /// A write replaces the whole value, so a change starts from the store and not from the last refresh.
    func latestValue() async -> Result<Value, ClientProxyError> {
        await applyStoredValue().map { subject.value }
    }
    
    func set(_ value: Value) async -> Result<Void, ClientProxyError> {
        let value = decode(encode(value))
        latestRequest += 1
        apply(value)
        
        let request = latestRequest
        let previousWrite = writeTask
        let task = Task { [weak self] () -> Result<Void, ClientProxyError> in
            _ = await previousWrite?.value
            guard let self else { return .success(()) }
            return await write(value, request: request)
        }
        writeTask = task
        
        let result = await task.value
        if hasSkippedRead, writeTask == nil {
            hasSkippedRead = false
            await refresh(syncDate: nil)
        }
        return result
    }
    
    /// `syncDate` is when the sync that asked for this finished, or nil when no sync did.
    func refresh(syncDate: Date?) async {
        if let syncDate {
            lastSync = syncDate
        }
        guard !isRefreshing else {
            needsRefresh = true
            return
        }
        
        isRefreshing = true
        repeat {
            needsRefresh = false
            _ = await applyStoredValue()
        } while needsRefresh
        isRefreshing = false
    }
    
    private func write(_ value: Value, request: Int) async -> Result<Void, ClientProxyError> {
        let result = await clientProxy.setAccountData(type: accountDataType, content: encode(value))
        switch result {
        case .success:
            fallbackValue = value
            hasConfirmedWrite = true
            recentWrites.append(value)
            isNewestWriteEchoed = false
            echoDeadline = Date.now.addingTimeInterval(echoTimeout)
        case .failure(let error):
            MXLog.error("Failed storing \(accountDataType): \(error)")
            if request == latestRequest {
                apply(fallbackValue)
            }
        }
        // Not left to the caller: an edit that resumed in between would take the rollback for a write in progress.
        if request == latestRequest {
            writeTask = nil
        }
        return result
    }
    
    private func applyStoredValue() async -> Result<Void, ClientProxyError> {
        readCount += 1
        let read = readCount
        // Captured before the read: a sync landing meanwhile reruns it.
        let lastSync = lastSync
        let storedValue: Value?
        switch await clientProxy.accountData(type: accountDataType) {
        case .success(let content):
            storedValue = content.map(decode)
        case .failure(let error):
            return .failure(error)
        }
        
        // Edits and refreshes read on their own, so an older read can finish last.
        guard read > latestRead else { return .success(()) }
        latestRead = read
        
        guard writeTask == nil else {
            hasSkippedRead = true
            return .success(())
        }
        
        if let newestWrite = recentWrites.last {
            // Without a sync since the deadline the store can still be older than these writes.
            let isEchoOverdue = lastSync.map { echoDeadline <= $0 } ?? false
            if !isEchoOverdue, storedValue == newestWrite {
                // Undoing an edit writes the original value again, so the echo of the edit itself may still follow.
                isNewestWriteEchoed = true
            } else if isEchoOverdue || (isNewestWriteEchoed && !recentWrites.contains { $0 == storedValue }) {
                recentWrites = []
            } else {
                return .success(())
            }
        }
        
        if let storedValue {
            fallbackValue = storedValue
            apply(storedValue)
        } else if !hasConfirmedWrite, lastSync != nil {
            // Before the first sync, nothing stored may only mean the account data has not arrived yet.
            let emptyValue = decode(nil)
            fallbackValue = emptyValue
            apply(emptyValue)
        }
        return .success(())
    }
    
    private func apply(_ value: Value) {
        guard value != subject.value else { return }
        subject.send(value)
        cache.save(encode(value), type: accountDataType)
    }
}
