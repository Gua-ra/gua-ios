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
    /// The values the server accepted, oldest first, until the store has caught up with them. A later write that fails must not clear them.
    private var recentWrites: [Value] = []
    private var isNewestWriteEchoed = false
    /// What the store held besides this device's writes while they were pending.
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
        
        // A sync after an interruption holds every write accepted before it, so the store wins without waiting for their echo.
        clientProxy.isRoomListSyncedPublisher
            .filter { !$0 }
            .sink { [weak self] _ in
                guard let self else { return }
                echoDeadline = min(echoDeadline, .now)
            }
            .store(in: &cancellables)
        
        let syncUpdates = clientProxy.actionsPublisher.filter(\.isSyncUpdate).map { _ in }
        // Not held by the throttle below: an edit released by a sync reads the store at once.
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
    
    /// Shows the edit at once; a failed write puts the stored value back. `edit` returns false when there is nothing to store.
    /// A write replaces the whole value, so the edit starts from the store and not from the last refresh,
    /// and waits for the store to hold what other devices changed while this one was offline.
    func update(_ edit: @escaping (inout Value) -> Bool) async -> Result<Void, ClientProxyError> {
        // Takes its place in line before anything suspends: edits that wait for the same sync resume together.
        let previousEdit = editTask
        let task = Task { () -> Result<Write?, ClientProxyError> in
            let isSynced = await waitForSync()
            _ = await previousEdit?.value
            // The connection can have been lost while the previous edit waited for a write.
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
            // A write that failed since the read was skipped leaves an older value behind, so the store is read again.
            if hasSkippedRead, writeTask == nil {
                continue
            }
            
            var value = subject.value
            if edit(&value) {
                return .success(enqueueWrite(value))
            }
            // What makes the edit unnecessary is only shown so far, and goes away if its write fails.
            guard let writeTask else { return .success(nil) }
            _ = await writeTask.value
            // That write can have failed because the connection was lost.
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
        if let storedValue, storedValue != subject.value {
            otherValues.append(storedValue)
        }
        
        guard writeTask == nil else {
            hasSkippedRead = true
            return .success(())
        }
        hasSkippedRead = false
        
        if let newestWrite = recentWrites.last {
            // Without a sync since the deadline the store can still be older than these writes.
            let isEchoOverdue = lastSync.map { echoDeadline <= $0 } ?? false
            if !isEchoOverdue, storedValue == newestWrite, otherValues.contains(newestWrite) || recentWrites.dropLast().contains(newestWrite) {
                // Undoing an edit writes an earlier value again, so this may not be the echo yet, and the edit itself may still follow.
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
