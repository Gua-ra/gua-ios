//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// How a card stands, for its line about the age of the values and its action below them.
nonisolated enum ServiceCardStatus: Hashable, Sendable {
    /// The card has no current values and never changes.
    case fixed
    /// The message's own values. The person can connect to see current ones.
    case notConnected
    /// `asOf` is nil while only the message's own values are known.
    case connected(asOf: Date?, hasFailed: Bool)
    /// The service no longer offers this card to this person.
    case unavailable
}

/// What a tap on the button that pays does. The other buttons always open their address.
nonisolated enum ServiceCardPayAction: Hashable, Sendable {
    /// The button is not shown.
    case hidden
    case connect
    case paymentSheet
    case openURL
}

nonisolated struct ServiceCardPresentation: Hashable, Sendable {
    let content: ServiceCardContent
    let status: ServiceCardStatus
    let isRefreshing: Bool
    let payAction: ServiceCardPayAction
}

/// The connections of one account to approved services, and the current values of their cards.
@Observable
final class ServiceCards {
    private struct CardID: Hashable {
        let service: String
        let ref: String
    }
    
    private enum Outcome {
        case received, failed, notFound
    }
    
    private struct Attempt {
        let outcome: Outcome
        let date: Date
    }
    
    private struct Refresh {
        let id: UUID
        /// How many cards of the service had been seen when it started.
        let seenCards: Int
        let task: Task<Void, Never>
    }
    
    private static let maxSnapshots = 24
    /// When a failed first read may be repeated without the person asking.
    private static let defaultRefreshAfter: TimeInterval = 60
    /// A service's clock may run this far behind its homeserver's.
    private static let serviceClockMargin: TimeInterval = 30
    
    let approvals: ServiceCardApprovalsProtocol
    private let userID: String
    private let api: ServiceCardsAPIProtocol
    private let store: ServiceCardsStoreProtocol
    private let hasLeftRoom: (String) async -> Bool
    private let now: () -> Date
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    
    /// By the origin of the service.
    private var connections: [String: ServiceConnection] = [:]
    private var attempts: [CardID: Attempt] = [:]
    private var refreshes: [CardID: Refresh] = [:]
    
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var hasSignedOut = false
    @ObservationIgnored private var isConnecting = false
    /// How many views show each card. A reused cell can appear in its new place before it disappears from the old one.
    @ObservationIgnored private var visibleCards: [CardID: Int] = [:]
    @ObservationIgnored private var paymentRequests: Set<CardID> = []
    /// Cards to read as soon as their payment request ends.
    @ObservationIgnored private var waitingRefreshes: Set<CardID> = []
    @ObservationIgnored private var pausedUntil: [String: Date] = [:]
    /// When the cards of each service were sent, on the homeserver's clock, in the order they were first seen.
    @ObservationIgnored private var seenCards: [String: [Date]] = [:]
    /// How many of its service's `seenCards` there were when the read that gave each saved answer started.
    @ObservationIgnored private var seenCardsAtRead: [CardID: Int] = [:]
    @ObservationIgnored private var roomsBeingChecked: Set<String> = []
    
    /// - Parameters:
    ///   - joinedRoomIDsPublisher: The joined rooms. It can lag, so a missing room is checked before anything is deleted.
    ///   - hasLeftRoom: Asks whether the person is certainly no longer in a room.
    ///   - foregroundPublisher: Fires when the app returns to the foreground.
    init(userID: String,
         approvals: ServiceCardApprovalsProtocol,
         api: ServiceCardsAPIProtocol,
         store: ServiceCardsStoreProtocol,
         joinedRoomIDsPublisher: AnyPublisher<Set<String>, Never>,
         hasLeftRoom: @escaping (String) async -> Bool,
         foregroundPublisher: AnyPublisher<Void, Never>,
         now: @escaping () -> Date = Date.init) {
        self.userID = userID
        self.approvals = approvals
        self.api = api
        self.store = store
        self.hasLeftRoom = hasLeftRoom
        self.now = now
        
        loadIfNeeded()
        
        guard !approvals.isEmpty else { return }
        joinedRoomIDsPublisher
            .sink { [weak self] in self?.joinedRoomsChanged($0) }
            .store(in: &cancellables)
        foregroundPublisher
            .sink { [weak self] in self?.returnedToForeground() }
            .store(in: &cancellables)
    }
    
    // MARK: - Cards
    
    func presentation(of message: ServiceCardMessage) -> ServiceCardPresentation {
        let card = message.card
        guard let cardID = cardID(of: message) else {
            return presentation(of: card, status: .fixed, payAction: .openURL)
        }
        guard let connection = connections[cardID.service] else {
            return presentation(of: card, status: .notConnected, payAction: .connect)
        }
        
        let attempt = attempts[cardID]
        if attempt?.outcome == .notFound {
            return presentation(of: card, status: .unavailable, payAction: .hidden)
        }
        
        let snapshot = connection.snapshots[cardID.ref]?.snapshot
        let payAction: ServiceCardPayAction = switch snapshot?.pay {
        case .sheet: .paymentSheet
        case .portal, nil: .openURL
        case .hidden: .hidden
        }
        return presentation(of: card,
                            content: snapshot?.content,
                            status: .connected(asOf: snapshot?.asOf, hasFailed: attempt?.outcome == .failed),
                            isRefreshing: refreshes[cardID] != nil,
                            payAction: payAction)
    }
    
    /// - Parameter sentAt: When the homeserver received the card's event.
    func cardAppeared(_ message: ServiceCardMessage, sentAt: Date) {
        let cardID = cardID(of: message)
        if let cardID {
            visibleCards[cardID, default: 0] += 1
        }
        
        loadIfNeeded()
        removeUnusableConnections()
        guard approvals.isApproved(message.source), let connection = validConnection(to: message.source.service) else { return }
        // Before the ref check: a confirmation has no ref, yet it reports a change.
        sawCard(of: message.source.service, sentAt: sentAt)
        guard let cardID else { return }
        if !connection.sources.contains(message.source) {
            update(cardID.service) { $0.sources.insert(message.source) }
        }
        refresh(cardID, onlyIfOld: true)
    }
    
    func cardDisappeared(_ message: ServiceCardMessage) {
        guard let cardID = cardID(of: message), let count = visibleCards[cardID] else { return }
        visibleCards[cardID] = count > 1 ? count - 1 : nil
    }
    
    /// The person asked for current values.
    func refresh(_ message: ServiceCardMessage) {
        guard let cardID = cardID(of: message), approvals.isApproved(message.source) else { return }
        refresh(cardID, onlyIfOld: false)
    }
    
    /// Waits for the read of this card that is running, if there is one.
    func waitForRefresh(of message: ServiceCardMessage) async {
        guard let cardID = cardID(of: message) else { return }
        await refreshes[cardID]?.task.value
    }
    
    // MARK: - Connection
    
    /// Sends the person through the service's own sign-in, then reads the cards on screen.
    func connect(to source: ServiceCardSource, presenter: ServiceConnectPresenterProtocol) async -> Result<Void, ServiceConnectError> {
        guard !isConnecting else { return .failure(.busy) }
        isConnecting = true
        defer { isConnecting = false }
        
        loadIfNeeded()
        let attempt = ServiceConnectAttempt(service: source.service, startedAt: now())
        guard hasLoaded, !hasSignedOut, approvals.isApproved(source), let url = attempt.url else { return .failure(.failed) }
        
        let answer = await presenter.present(url).flatMap { attempt.code(from: $0, at: now()) }
        guard !hasSignedOut else { return .failure(.cancelled) }
        
        let code: ServiceSecret
        switch answer {
        case .success(let returnedCode):
            code = returnedCode
        case .failure(let error):
            return .failure(error)
        }
        
        guard case .success(let grant) = await api.connect(service: source.service, code: code, verifier: attempt.verifier) else {
            return .failure(.failed)
        }
        guard !hasSignedOut else {
            disconnect(source.service, token: grant.token)
            return .failure(.cancelled)
        }
        
        removeConnection(to: source.service)
        connections[source.service] = ServiceConnection(token: grant.token,
                                                        expiresAt: now().addingTimeInterval(grant.expiresIn),
                                                        sources: [source])
        save()
        for cardID in visibleCards.keys where cardID.service == source.service {
            refresh(cardID, onlyIfOld: false)
        }
        return .success(())
    }
    
    /// Deletes everything at once. The service hears about it afterwards, which never delays the sign-out.
    func signOut() {
        loadIfNeeded()
        hasSignedOut = true
        
        let endedConnections = connections
        for service in connections.keys {
            removeConnection(to: service)
        }
        removeSavedConnections()
        for (service, connection) in endedConnections {
            disconnect(service, token: connection.token)
        }
    }
    
    // MARK: - Payment
    
    /// Read once per opening of the sheet, and kept by the sheet only.
    func paymentSheet(for message: ServiceCardMessage) async -> Result<ServicePaymentSheet, ServiceCardsError> {
        guard let service = cardID(of: message)?.service, let token = token(for: message) else { return .failure(.notConnected) }
        if let pause = remainingPause(of: service) {
            return .failure(.rateLimited(retryAfter: pause))
        }
        let result = await api.paymentSheet(service: service, token: token)
        // This address names no card, so a 404 says nothing about one.
        return checked(result, service: service, token: token, cardID: nil).map { $0.formatting(in: message.locale) }
    }
    
    /// Also reads the card again, because it is older than this answer.
    func payment(for message: ServiceCardMessage) async -> Result<ServicePayment, ServiceCardsError> {
        let result = await paymentRequest(for: message) { [api] cardID, token in
            await api.payment(ref: cardID.ref, service: cardID.service, token: token)
        }
        if case .success = result {
            refresh(message)
        }
        return result
    }
    
    func paymentCode(for message: ServiceCardMessage, option: String, minor: Int64) async -> Result<ServicePaymentCodeAnswer, ServiceCardsError> {
        await paymentRequest(for: message) { [api] cardID, token in
            await api.paymentCode(ref: cardID.ref, option: option, minor: minor, service: cardID.service, token: token)
        }
    }
    
    func paymentSheetClosed(for message: ServiceCardMessage) {
        refresh(message)
    }
    
    /// The app that opened last in the payment sheet, to mark it the next time.
    func lastUsedAppID(for message: ServiceCardMessage) -> String? {
        connections[message.source.service]?.lastUsedAppID
    }
    
    func setLastUsedAppID(_ appID: String, for message: ServiceCardMessage) {
        update(message.source.service) { $0.lastUsedAppID = appID }
    }
    
    /// By app ID, for the apps that have two targets.
    func chosenTargetIDs(for message: ServiceCardMessage) -> [String: String] {
        connections[message.source.service]?.chosenTargetIDs ?? [:]
    }
    
    func setChosenTargetID(_ targetID: String, appID: String, for message: ServiceCardMessage) {
        update(message.source.service) { $0.chosenTargetIDs[appID] = targetID }
    }
    
    // MARK: - Private
    
    private func cardID(of message: ServiceCardMessage) -> CardID? {
        message.card.ref.map { CardID(service: message.source.service, ref: $0) }
    }
    
    private func presentation(of card: ServiceCard,
                              content: ServiceCardContent? = nil,
                              status: ServiceCardStatus,
                              isRefreshing: Bool = false,
                              payAction: ServiceCardPayAction) -> ServiceCardPresentation {
        ServiceCardPresentation(content: content ?? card.content,
                                status: status,
                                isRefreshing: isRefreshing,
                                payAction: card.pay == nil ? .hidden : payAction)
    }
    
    private func returnedToForeground() {
        loadIfNeeded()
        removeUnusableConnections()
        for cardID in visibleCards.keys {
            refresh(cardID, onlyIfOld: false)
        }
    }
    
    private func joinedRoomsChanged(_ joinedRoomIDs: Set<String>) {
        let roomIDs = Set(connections.values.flatMap(\.sources).map(\.roomID))
        for roomID in roomIDs.subtracting(joinedRoomIDs) where roomsBeingChecked.insert(roomID).inserted {
            Task {
                if await hasLeftRoom(roomID) {
                    removeSources { $0.roomID == roomID }
                }
                roomsBeingChecked.remove(roomID)
            }
        }
    }
    
    // MARK: Requests
    
    /// One request per card at a time: a running one answers for this call too, and a payment request goes first.
    private func refresh(_ cardID: CardID, onlyIfOld: Bool) {
        guard let connection = validConnection(to: cardID.service),
              refreshes[cardID] == nil,
              !onlyIfOld || isOld(cardID, connection: connection) else {
            return
        }
        guard !paymentRequests.contains(cardID) else {
            waitingRefreshes.insert(cardID)
            return
        }
        guard remainingPause(of: cardID.service) == nil else {
            return failed(cardID)
        }
        
        let id = UUID()
        let token = connection.token
        let task = Task { [weak self, api] in
            let result = await api.card(ref: cardID.ref, service: cardID.service, token: token)
            self?.finishRefresh(of: cardID, id: id, token: token, result: result)
        }
        refreshes[cardID] = Refresh(id: id, seenCards: seenCards[cardID.service, default: []].count, task: task)
    }
    
    /// A refresh that was replaced or whose connection ended changes nothing, however late its answer comes.
    private func finishRefresh(of cardID: CardID, id: UUID, token: ServiceSecret, result: Result<ServiceCardSnapshot, ServiceCardsError>) {
        guard let refresh = refreshes[cardID], refresh.id == id else { return }
        refreshes[cardID] = nil
        
        switch checked(result, service: cardID.service, token: token, cardID: cardID) {
        case .success(let snapshot):
            attempts[cardID] = Attempt(outcome: .received, date: now())
            seenCardsAtRead[cardID] = refresh.seenCards
            keep(snapshot, for: cardID)
            if missesNewerCard(cardID, snapshot: snapshot) {
                self.refresh(cardID, onlyIfOld: false)
            }
        case .failure(.notConnected), .failure(.notFound), .failure(.cancelled):
            break
        case .failure(.rateLimited), .failure(.rejected), .failure(.unavailable), .failure(.invalidAnswer):
            failed(cardID)
        }
    }
    
    /// A card that is no longer offered stays that way until an answer says otherwise.
    private func failed(_ cardID: CardID) {
        let isUnavailable = attempts[cardID]?.outcome == .notFound
        attempts[cardID] = Attempt(outcome: isUnavailable ? .notFound : .failed, date: now())
    }
    
    private func paymentRequest<Value: Sendable>(for message: ServiceCardMessage,
                                                 _ request: (CardID, ServiceSecret) async -> Result<Value, ServiceCardsError>) async -> Result<Value, ServiceCardsError> {
        guard let cardID = cardID(of: message), let token = token(for: message) else { return .failure(.notConnected) }
        if let pause = remainingPause(of: cardID.service) {
            return .failure(.rateLimited(retryAfter: pause))
        }
        guard paymentRequests.insert(cardID).inserted else { return .failure(.cancelled) }
        if refreshes[cardID] != nil {
            cancelRefresh(of: cardID)
            waitingRefreshes.insert(cardID)
        }
        
        let result = await checked(request(cardID, token), service: cardID.service, token: token, cardID: cardID)
        paymentRequests.remove(cardID)
        if waitingRefreshes.remove(cardID) != nil {
            refresh(cardID, onlyIfOld: false)
        }
        return result
    }
    
    /// Applies what an answer says about the connection and the card. Nothing counts once the connection it used is gone.
    private func checked<Value>(_ result: Result<Value, ServiceCardsError>,
                                service: String,
                                token: ServiceSecret,
                                cardID: CardID?) -> Result<Value, ServiceCardsError> {
        guard connections[service]?.token == token else { return .failure(.notConnected) }
        
        switch result {
        case .failure(.notConnected):
            MXLog.info("The service ended a connection, removing it.")
            removeConnection(to: service)
            save()
        case .failure(.notFound):
            guard let cardID else { break }
            attempts[cardID] = Attempt(outcome: .notFound, date: now())
            update(service) { $0.snapshots[cardID.ref] = nil }
        case .failure(.rateLimited(let retryAfter)):
            pausedUntil[service] = now().addingTimeInterval(retryAfter)
        case .success, .failure:
            break
        }
        return result
    }
    
    private func cancelRefresh(of cardID: CardID) {
        refreshes.removeValue(forKey: cardID)?.task.cancel()
    }
    
    private func remainingPause(of service: String) -> TimeInterval? {
        guard let remaining = pausedUntil[service]?.timeIntervalSince(now()), remaining > 0 else { return nil }
        return remaining
    }
    
    /// Reads the cards on screen again if this one may report a change that their answers miss.
    private func sawCard(of service: String, sentAt: Date) {
        guard !seenCards[service, default: []].contains(sentAt) else { return }
        seenCards[service, default: []].append(sentAt)
        for cardID in visibleCards.keys where cardID.service == service {
            refresh(cardID, onlyIfOld: true)
        }
    }
    
    private func isOld(_ cardID: CardID, connection: ServiceConnection) -> Bool {
        let saved = connection.snapshots[cardID.ref]
        // Without an answer to go by, the last attempt decides when the next one may start.
        if let attempt = attempts[cardID], saved == nil || attempt.outcome == .failed {
            return !isWithin(Self.defaultRefreshAfter, since: attempt.date)
        }
        guard let saved else { return true }
        return missesNewerCard(cardID, snapshot: saved.snapshot) || !isWithin(saved.snapshot.refreshAfter, since: saved.receivedAt)
    }
    
    /// Whether a card seen since the answer was asked for may report a change. Server times only, as a phone's clock can be off.
    private func missesNewerCard(_ cardID: CardID, snapshot: ServiceCardSnapshot) -> Bool {
        seenCards[cardID.service, default: []]
            .dropFirst(seenCardsAtRead[cardID] ?? 0)
            .contains { sentAt in snapshot.asOf < sentAt.addingTimeInterval(Self.serviceClockMargin) }
    }
    
    /// False for a date in the future, as after the clock was set back.
    private func isWithin(_ interval: TimeInterval, since date: Date) -> Bool {
        (0..<interval).contains(now().timeIntervalSince(date))
    }
    
    private func token(for message: ServiceCardMessage) -> ServiceSecret? {
        guard approvals.isApproved(message.source) else { return nil }
        return validConnection(to: message.source.service)?.token
    }
    
    // MARK: Connections
    
    /// Reading fails while the device is locked. Nothing is saved until it worked, so that no connection is overwritten.
    private func loadIfNeeded() {
        guard !hasLoaded, !hasSignedOut else { return }
        do {
            // Without approvals nothing can be used, so there is nothing to read either.
            if approvals.isEmpty {
                try store.removeConnections(forUserID: userID)
            } else {
                connections = try store.connections(forUserID: userID)
            }
            hasLoaded = true
        } catch {
            MXLog.error("Failed reading the service connections: \(error)")
            return
        }
        removeUnusableConnections()
    }
    
    /// The expiry date is not checked: it is computed on this device's clock, which can be set ahead. The service's
    /// own refusal ends a connection.
    private func removeUnusableConnections() {
        removeSources { !approvals.isApproved($0) }
    }
    
    private func removeSources(where isRemoved: (ServiceCardSource) -> Bool) {
        for (service, connection) in connections {
            let sources = connection.sources.filter { !isRemoved($0) }
            guard sources.count < connection.sources.count || sources.isEmpty else { continue }
            if sources.isEmpty {
                removeConnection(to: service)
                save()
            } else {
                update(service) { $0.sources = sources }
            }
        }
    }
    
    private func validConnection(to service: String) -> ServiceConnection? {
        guard !hasSignedOut else { return nil }
        return connections[service]
    }
    
    /// Leaves saving to the caller.
    private func removeConnection(to service: String) {
        connections[service] = nil
        pausedUntil[service] = nil
        for cardID in refreshes.keys where cardID.service == service {
            cancelRefresh(of: cardID)
        }
        for cardID in attempts.keys where cardID.service == service {
            attempts[cardID] = nil
        }
    }
    
    private func keep(_ snapshot: ServiceCardSnapshot, for cardID: CardID) {
        update(cardID.service) { connection in
            connection.snapshots[cardID.ref] = ServiceConnection.SavedSnapshot(snapshot: snapshot, receivedAt: now())
            if connection.snapshots.count > Self.maxSnapshots,
               let oldest = connection.snapshots.min(by: { $0.value.receivedAt < $1.value.receivedAt })?.key {
                connection.snapshots[oldest] = nil
            }
        }
    }
    
    private func update(_ service: String, _ change: (inout ServiceConnection) -> Void) {
        guard var connection = connections[service] else { return }
        change(&connection)
        guard connection != connections[service] else { return }
        connections[service] = connection
        save()
    }
    
    private func save() {
        guard hasLoaded, !hasSignedOut else { return }
        do {
            try store.setConnections(connections, forUserID: userID)
        } catch {
            MXLog.error("Failed saving the service connections: \(error)")
        }
    }
    
    private func removeSavedConnections() {
        do {
            try store.removeConnections(forUserID: userID)
        } catch {
            MXLog.error("Failed removing the service connections: \(error)")
        }
    }
    
    private func disconnect(_ service: String, token: ServiceSecret) {
        Task { [api] in
            await api.disconnect(service: service, token: token)
        }
    }
}
