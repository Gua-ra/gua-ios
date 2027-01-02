//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

/// Re-reads the store after each sync because the SDK does not support observing custom account data.
final class AccountDataSetting<Value: Equatable & Sendable> {
    private typealias Write = Task<Result<Void, ClientProxyError>, Never>
    
    let accountDataType: String
    
    private let clientProxy: ClientProxyProtocol
    private let cache: AccountDataCacheProtocol
    private let decode: (String?) -> Value
    private let encode: (Value) -> String
    private let echoTimeout: TimeInterval
    private let syncTimeout: DispatchQueue.SchedulerTimeType.Stride
    private let syncThrottle: DispatchQueue.SchedulerTimeType.Stride
    private let subject: CurrentValueSubject<Value, Never>
    
    private var fallbackValue: Value
    /// Writes accepted by the homeserver but not yet reflected in the store, oldest first. A failed write must not clear them.
    private var recentWrites: [Value] = []
    private var isNewestWriteEchoed = false
    /// Other values that the store can still return while writes are pending. A write equal to one of them has an ambiguous echo.
    private var otherValues: [Value] = []
    private var echoDeadline = Date.distantPast
    private var latestRequest = 0
    private var editTask: Task<Result<Write?, ClientProxyError>, Never>?
    private var writeTask: Write?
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
         syncTimeout: DispatchQueue.SchedulerTimeType.Stride = .seconds(10),
         syncThrottle: DispatchQueue.SchedulerTimeType.Stride = .seconds(5)) {
        self.accountDataType = accountDataType
        self.clientProxy = clientProxy
        self.cache = cache
        self.decode = decode
        self.encode = encode
        self.echoTimeout = echoTimeout
        self.syncTimeout = syncTimeout
        self.syncThrottle = syncThrottle
        
        let cachedValue = decode(cache.load(type: accountDataType))
        subject = CurrentValueSubject(cachedValue)
        fallbackValue = cachedValue
    }
    
    func start() {
        guard !isStarted else { return }
        isStarted = true
        
        // The first sync after an interruption includes all previously accepted writes. End the echo timeout early.
        clientProxy.isRoomListSyncedPublisher
            .filter { !$0 }
            .sink { [weak self] _ in
                guard let self else { return }
                echoDeadline = min(echoDeadline, .now)
            }
            .store(in: &cancellables)
        
        let syncUpdates = clientProxy.actionsPublisher.filter(\.isSyncUpdate).map { _ in }
        // Not throttled because an edit can read the store immediately after the sync.
        syncUpdates
            .sink { [weak self] in self?.lastSync = .now }
            .store(in: &cancellables)
        syncUpdates
            .prepend(())
            .throttle(for: syncThrottle, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in
                Task { await self?.refresh(syncDate: nil) }
            }
            .store(in: &cancellables)
    }
    
    /// `edit` returns false to skip the write. A write replaces the entire value and must start from the synced store.
    /// Otherwise, changes from other devices would be lost.
    func update(_ edit: @escaping (inout Value) -> Bool) async -> Result<Void, ClientProxyError> {
        // Chain the edit before the first suspension point. Edits resumed by the same sync have no defined order.
        let previousEdit = editTask
        let task = Task { () -> Result<Write?, ClientProxyError> in
            let isSynced = await waitForSync()
            _ = await previousEdit?.value
            // The connection can be lost while awaiting the previous edit.
            guard isSynced, clientProxy.isRoomListSyncedPublisher.value else { return .failure(.notSynced) }
            return await startWrite(edit)
        }
        editTask = task
        
        switch await task.value {
        case .success(let write):
            let result = await write?.value ?? .success(())
            if hasSkippedRead, writeTask == nil {
                await refresh(syncDate: nil)
            }
            return result
        case .failure(let error):
            return .failure(error)
        }
    }
    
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
    
    private func waitForSync() async -> Bool {
        guard !clientProxy.isRoomListSyncedPublisher.value else { return true }
        let synced = clientProxy.isRoomListSyncedPublisher
            .first { $0 }
            .timeout(syncTimeout, scheduler: DispatchQueue.main)
        for await _ in synced.values {
            return true
        }
        return false
    }
    
    private func startWrite(_ edit: (inout Value) -> Bool) async -> Result<Write?, ClientProxyError> {
        while true {
            if case .failure(let error) = await applyStoredValue() {
                return .failure(error)
            }
            // After a failed write, the rolled-back value can be older than the skipped read. Read the store again.
            if hasSkippedRead, writeTask == nil {
                continue
            }
            
            var value = subject.value
            if edit(&value) {
                return .success(enqueueWrite(value))
            }
            // The edit is redundant only if the pending write succeeds. If it fails, its value is rolled back and the edit must be reapplied.
            guard let writeTask else { return .success(nil) }
            _ = await writeTask.value
            guard await waitForSync() else { return .failure(.notSynced) }
        }
    }
    
    private func enqueueWrite(_ value: Value) -> Write {
        let value = decode(encode(value))
        latestRequest += 1
        apply(value)
        
        let request = latestRequest
        let previousWrite = writeTask
        let task = Write { [weak self] in
            _ = await previousWrite?.value
            guard let self else { return .success(()) }
            return await write(value, request: request)
        }
        writeTask = task
        return task
    }
    
    private func write(_ value: Value, request: Int) async -> Result<Void, ClientProxyError> {
        let result = await clientProxy.setAccountData(type: accountDataType, content: encode(value))
        switch result {
        case .success:
            if recentWrites.isEmpty {
                otherValues.append(fallbackValue)
            }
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
        // Clear `writeTask` before returning. An edit that resumes before the caller would otherwise treat the rollback as a pending write.
        if request == latestRequest {
            writeTask = nil
        }
        return result
    }
    
    private func applyStoredValue() async -> Result<Void, ClientProxyError> {
        readCount += 1
        let read = readCount
        // Captured before the read because a sync can complete while it is in progress.
        let lastSync = lastSync
        let storedValue: Value?
        switch await clientProxy.accountData(type: accountDataType) {
        case .success(let content):
            storedValue = content.map(decode)
        case .failure(let error):
            return .failure(error)
        }
        
        guard read > latestRead else { return .success(()) }
        latestRead = read
        if let storedValue, storedValue != subject.value {
            otherValues.append(storedValue)
        }
        
        guard writeTask == nil else {
            hasSkippedRead = true
            return .success(())
        }
        hasSkippedRead = false
        
        if let newestWrite = recentWrites.last {
            // The store can predate these writes until a sync completes after the deadline.
            let isEchoOverdue = lastSync.map { echoDeadline <= $0 } ?? false
            if !isEchoOverdue, storedValue == newestWrite, otherValues.contains(newestWrite) || recentWrites.dropLast().contains(newestWrite) {
                // If the newest write restores an earlier value, the match can be a stale read. Do not clear `recentWrites` yet.
                isNewestWriteEchoed = true
            } else if isEchoOverdue || storedValue == newestWrite || (isNewestWriteEchoed && !recentWrites.contains { $0 == storedValue }) {
                recentWrites = []
            } else {
                return .success(())
            }
        }
        if recentWrites.isEmpty {
            otherValues = []
        }
        
        if let storedValue {
            fallbackValue = storedValue
            apply(storedValue)
        } else if !hasConfirmedWrite, lastSync != nil {
            // Before the first sync, a missing value can mean that account data has not been received yet.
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
