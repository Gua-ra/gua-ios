//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import KeychainAccess
import Testing

struct ServiceCardsTests {
    private let service = "https://craft.example.org"
    private let userID = "@me:example.org"
    private let api = ServiceCardsAPIMock()
    private let store = InMemoryServiceCardsStore()
    private let presenter = ServiceConnectPresenterMock()
    private let clock = Clock()
    private let rooms = PassthroughSubject<Set<String>, Never>()
    private let foreground = PassthroughSubject<Void, Never>()
    private let leftRooms = LeftRooms()
    
    init() {
        api.cardRefServiceTokenClosure = { _, _, _ in .success(Self.snapshot()) }
        api.connectServiceCodeVerifierReturnValue = .success(ServiceConnectionGrant(token: ServiceSecret("token"), expiresIn: 1000))
        presenter.presentClosure = { .success(Self.returnURL(for: $0)) }
    }
    
    @Test
    func cardWithoutRefIsNotRefreshed() async throws {
        let cards = try makeCards(connected: true)
        let message = message(ref: nil)
        
        cards.cardAppeared(message)
        cards.refresh(message)
        await settle()
        
        #expect(cards.presentation(of: message) == .init(content: message.card.content, status: .fixed, isRefreshing: false, payAction: .openURL))
        #expect(!api.cardRefServiceTokenCalled)
    }
    
    @Test
    func showsMessageValuesWithoutAConnection() async throws {
        let cards = try makeCards()
        
        cards.cardAppeared(message())
        cards.refresh(message())
        foreground.send()
        await settle()
        
        #expect(cards.presentation(of: message()) == .init(content: message().card.content, status: .notConnected, isRefreshing: false, payAction: .connect))
        #expect(cards.presentation(of: message(pay: nil)).payAction == .hidden)
        #expect(!api.cardRefServiceTokenCalled)
        #expect(await cards.payment(for: message()) == .failure(.notConnected))
        #expect(await cards.paymentSheet(for: message()) == .failure(.notConnected))
        #expect(await cards.paymentCode(for: message(), option: "all", minor: 1) == .failure(.notConnected))
    }
    
    @Test
    func connectedCardShowsCurrentValues() async throws {
        let cards = try makeCards(connected: true)
        #expect(cards.presentation(of: message()).status == .connected(asOf: nil, hasFailed: false))
        
        cards.cardAppeared(message())
        #expect(cards.presentation(of: message()).isRefreshing)
        #expect(cards.presentation(of: message()).content == message().card.content)
        await cards.waitForRefresh(of: message())
        
        #expect(cards.presentation(of: message()) == .init(content: Self.snapshot().content, status: .connected(asOf: Self.snapshot().asOf, hasFailed: false),
                                                           isRefreshing: false, payAction: .paymentSheet))
        #expect(try store.connections(forUserID: userID)[service]?.snapshots["pottery"]?.snapshot == Self.snapshot())
    }
    
    @Test(arguments: [(ServiceCardSnapshot.PayMode.sheet, ServiceCardPayAction.paymentSheet), (.portal, .openURL), (.hidden, .hidden)])
    func payActionFollowsTheSnapshot(pay: ServiceCardSnapshot.PayMode, action: ServiceCardPayAction) async throws {
        api.cardRefServiceTokenClosure = { _, _, _ in .success(Self.snapshot(pay: pay)) }
        let cards = try makeCards(connected: true)
        
        cards.cardAppeared(message())
        try await eventually { !cards.presentation(of: message()).isRefreshing }
        
        #expect(cards.presentation(of: message()).payAction == action)
        #expect(cards.presentation(of: message(pay: nil)).payAction == .hidden)
    }
    
    @Test
    func failedRefreshKeepsTheLastValues() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.unavailable) }
        
        cards.refresh(message())
        try await eventually { !cards.presentation(of: message()).isRefreshing }
        
        #expect(cards.presentation(of: message()) == .init(content: Self.snapshot().content, status: .connected(asOf: Self.snapshot().asOf, hasFailed: true),
                                                           isRefreshing: false, payAction: .paymentSheet))
    }
    
    @Test
    func appearanceRefreshesOnlyStaleValues() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot(refreshAfter: 300))
        
        clock.advance(by: 299)
        cards.cardAppeared(message())
        await settle()
        #expect(!api.cardRefServiceTokenCalled)
        
        clock.advance(by: 1)
        cards.cardAppeared(message())
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
    }
    
    @Test
    func appearanceRefreshesAfterTheClockIsSetBack() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        clock.advance(by: -10)
        cards.cardAppeared(message())
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
    }
    
    @Test
    func appearanceDoesNotImmediatelyRetryAFailedRefresh() async throws {
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.unavailable) }
        let cards = try makeCards(connected: true)
        
        for _ in 0..<3 {
            cards.cardAppeared(message())
            await settle()
        }
        #expect(api.cardRefServiceTokenCallsCount == 1)
        
        cards.refresh(message())
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 2, "A manual refresh must not be delayed after a failure.")
    }
    
    @Test
    func enteringForegroundRefreshesVisibleCards() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        // A reused cell can appear at its new position before it disappears from the old one.
        cards.cardAppeared(message())
        cards.cardDisappeared(message())
        await settle()
        #expect(!api.cardRefServiceTokenCalled)
        
        foreground.send()
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 1)
        
        cards.cardDisappeared(message())
        cards.cardDisappeared(message())
        foreground.send()
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 1)
    }
    
    @Test
    func newerCardRefreshesVisibleCardsOnce() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        
        for _ in 0..<2 {
            cards.cardAppeared(message(ref: nil), sentAt: Self.afterTheAnswer)
            await settle()
        }
        
        #expect(api.cardRefServiceTokenCallsCount == 1)
    }
    
    @Test
    func olderCardDoesNotTriggerARefresh() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        
        cards.cardAppeared(message(ref: nil), sentAt: Self.snapshot().asOf.addingTimeInterval(-3600))
        await settle()
        
        #expect(!api.cardRefServiceTokenCalled)
    }
    
    @Test
    func toleratesAServiceClockAheadOfTheHomeserver() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        
        cards.cardAppeared(message(ref: nil), sentAt: Self.snapshot().asOf.addingTimeInterval(-10))
        
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
    }
    
    @Test
    func newerCardRefreshesAnOffscreenCardOnItsNextAppearance() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        
        cards.cardAppeared(message(ref: nil), sentAt: Self.afterTheAnswer)
        await settle()
        #expect(!api.cardRefServiceTokenCalled)
        
        cards.cardAppeared(message())
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
    }
    
    @Test
    func refreshForANewerCardIsRetriedAfterAFailure() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot(refreshAfter: 86400))
        cards.cardAppeared(message())
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.unavailable) }
        cards.cardAppeared(message(ref: nil), sentAt: Self.afterTheAnswer)
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
        await settle()
        cards.cardAppeared(message())
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 1, "A failed refresh must not be retried before the minimum delay.")
        
        clock.advance(by: 60)
        cards.cardAppeared(message())
        try await eventually { api.cardRefServiceTokenCallsCount == 2 }
    }
    
    @Test
    func newerCardDuringARefreshTriggersAnotherRefresh() async throws {
        let pending = Pending<Result<ServiceCardSnapshot, ServiceCardsError>>()
        api.cardRefServiceTokenClosure = { _, _, _ in await pending.wait() }
        let cards = try makeCards(connected: true)
        cards.cardAppeared(message())
        try await eventually { pending.count == 1 }
        
        cards.cardAppeared(message(ref: nil), sentAt: Self.afterTheAnswer)
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 1)
        pending.answerAll(.success(Self.snapshot()))
        
        try await eventually { api.cardRefServiceTokenCallsCount == 2 }
        pending.answerAll(.success(Self.snapshot()))
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 2, "The second refresh started after the newer card and must not trigger another one.")
    }
    
    @Test
    func futureTimestampDoesNotSuppressLaterRefreshes() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        
        cards.cardAppeared(message(ref: nil), sentAt: .distantFuture)
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
        await settle()
        cards.cardAppeared(message(ref: nil), sentAt: Self.afterTheAnswer)
        
        try await eventually { api.cardRefServiceTokenCallsCount == 2 }
    }
    
    @Test
    func unapprovedNewerCardDoesNotTriggerARefresh() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        
        cards.cardAppeared(message(ref: nil, roomID: "!other:example.org"), sentAt: Self.afterTheAnswer)
        await settle()
        
        #expect(!api.cardRefServiceTokenCalled)
    }
    
    @Test
    func allowsOneConcurrentRequestPerRef() async throws {
        let pending = Pending<Result<ServiceCardSnapshot, ServiceCardsError>>()
        api.cardRefServiceTokenClosure = { _, _, _ in await pending.wait() }
        let cards = try makeCards(connected: true)
        
        cards.cardAppeared(message())
        cards.cardAppeared(message())
        cards.refresh(message())
        cards.cardAppeared(message(ref: "drawing"))
        try await eventually { pending.count == 2 }
        await settle()
        #expect(api.cardRefServiceTokenReceivedInvocations.map(\.ref).sorted() == ["drawing", "pottery"])
        
        pending.answerAll(.success(Self.snapshot()))
        try await eventually { !cards.presentation(of: message()).isRefreshing }
        cards.refresh(message())
        try await eventually { api.cardRefServiceTokenCallsCount == 3 }
        pending.answerAll(.success(Self.snapshot()))
    }
    
    @Test
    func unauthorizedResponseRemovesTheConnection() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.notConnected) }
        
        cards.refresh(message())
        try await eventually { cards.presentation(of: message()).status == .notConnected }
        
        #expect(cards.presentation(of: message()).content == message().card.content)
        #expect(store.connections.isEmpty)
        #expect(!api.disconnectServiceTokenCalled, "No disconnect request is needed after a 401.")
    }
    
    @Test
    func notFoundResponseRemovesTheValuesOfOneCard() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        api.cardRefServiceTokenClosure = { ref, _, _ in ref == "pottery" ? .failure(.notFound) : .success(Self.snapshot()) }
        
        cards.refresh(message(ref: "drawing"))
        cards.refresh(message())
        try await eventually { cards.presentation(of: message()).status == .unavailable }
        await settle()
        
        #expect(cards.presentation(of: message()).payAction == .hidden)
        #expect(cards.presentation(of: message()).content == message().card.content)
        #expect(try store.connections(forUserID: userID)[service]?.snapshots.keys.sorted() == ["drawing"])
        
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.unavailable) }
        cards.refresh(message())
        await settle()
        #expect(cards.presentation(of: message()).status == .unavailable)
        
        api.cardRefServiceTokenClosure = { _, _, _ in .success(Self.snapshot()) }
        cards.refresh(message())
        try await eventually { cards.presentation(of: message()).payAction == .paymentSheet }
    }
    
    @Test
    func rateLimitPausesCardAndPaymentRequestsToTheService() async throws {
        let cards = try makeCards(connected: true)
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.rateLimited(retryAfter: 30)) }
        cards.refresh(message())
        await settle()
        
        cards.refresh(message(ref: "drawing"))
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == 1)
        #expect(cards.presentation(of: message(ref: "drawing")).status == .connected(asOf: nil, hasFailed: true))
        clock.advance(by: 10)
        #expect(await cards.payment(for: message()) == .failure(.rateLimited(retryAfter: 20)))
        #expect(!api.paymentRefServiceTokenCalled)
        #expect(await cards.paymentSheet(for: message()) == .failure(.rateLimited(retryAfter: 20)))
        #expect(!api.paymentSheetServiceTokenCalled)
        
        clock.advance(by: 20)
        api.cardRefServiceTokenClosure = { _, _, _ in .success(Self.snapshot()) }
        cards.refresh(message())
        try await eventually { cards.presentation(of: message()).status == .connected(asOf: Self.snapshot().asOf, hasFailed: false) }
    }
    
    @Test
    func connectingStoresTheConnection() async throws {
        let cards = try makeCards()
        cards.cardAppeared(message())
        
        #expect(await cards.connect(to: message().source, presenter: presenter).isSuccess)
        try await eventually { cards.presentation(of: message()).payAction == .paymentSheet }
        
        #expect(presenter.presentReceivedInvocations.first?.absoluteString.hasPrefix("https://craft.example.org/conectar?") == true)
        #expect(api.connectServiceCodeVerifierReceivedArguments?.service == service)
        #expect(api.connectServiceCodeVerifierReceivedArguments?.code == ServiceSecret("code"))
        #expect(api.connectServiceCodeVerifierReceivedArguments?.verifier.value.count == 43)
        let saved = try #require(store.connections[userID]?[service])
        #expect(saved.token == ServiceSecret("token"))
        #expect(saved.expiresAt == clock.now.addingTimeInterval(1000))
        #expect(saved.sources == [message().source])
    }
    
    @Test
    func rejectsCallbackWithInvalidState() async throws {
        presenter.presentClosure = { _ in .success("https://gua.global/connect/return?code=code&state=wrong") }
        let cards = try makeCards()
        
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .invalidReturn)
        #expect(!api.connectServiceCodeVerifierCalled)
        #expect(cards.presentation(of: message()).status == .notConnected)
        #expect(store.connections.isEmpty)
    }
    
    @Test
    func rejectsExpiredCallback() async throws {
        presenter.presentClosure = { [clock] in
            clock.advance(by: 601)
            return .success(Self.returnURL(for: $0))
        }
        let cards = try makeCards()
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .invalidReturn)
        #expect(!api.connectServiceCodeVerifierCalled)
    }
    
    @Test
    func failedConnectionStoresNothing() async throws {
        let cards = try makeCards()
        
        presenter.presentClosure = { _ in .failure(.cancelled) }
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .cancelled)
        
        presenter.presentClosure = { .success(Self.returnURL(for: $0)) }
        api.connectServiceCodeVerifierReturnValue = .failure(.rejected(status: 400))
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .failed)
        #expect(store.connections.isEmpty)
        
        let other = ServiceCardSource(senderID: "@other:example.org", service: service, roomID: message().source.roomID)
        #expect(await cards.connect(to: other, presenter: presenter).error == .failed)
        #expect(presenter.presentCallsCount == 2, "The authorization page must not open for an unapproved source.")
    }
    
    @Test
    func allowsOneConcurrentConnectionAttempt() async throws {
        let pending = Pending<Result<URL, ServiceConnectError>>()
        presenter.presentClosure = { _ in await pending.wait() }
        let cards = try makeCards()
        
        let first = Task { await cards.connect(to: message().source, presenter: presenter) }
        try await eventually { pending.count == 1 }
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .busy)
        
        pending.answerAll(.failure(.cancelled))
        #expect(await first.value.error == .cancelled)
        let second = Task { await cards.connect(to: message().source, presenter: presenter) }
        try await eventually { pending.count == 1 }
        pending.answerAll(.failure(.failed))
        #expect(await second.value.error == .failed)
    }
    
    @Test
    func signOutDuringAuthorizationCancelsTheAttempt() async throws {
        let cards = try makeCards()
        presenter.presentClosure = {
            cards.signOut()
            return .success(Self.returnURL(for: $0))
        }
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .cancelled)
        #expect(!api.connectServiceCodeVerifierCalled)
    }
    
    @Test
    func signOutDuringTheCodeExchangeRevokesTheConnection() async throws {
        let pending = Pending<Result<ServiceConnectionGrant, ServiceCardsError>>()
        api.connectServiceCodeVerifierClosure = { _, _, _ in await pending.wait() }
        let cards = try makeCards()
        
        let connecting = Task { await cards.connect(to: message().source, presenter: presenter) }
        try await eventually { pending.count == 1 }
        cards.signOut()
        pending.answerAll(.success(ServiceConnectionGrant(token: ServiceSecret("late"), expiresIn: 1000)))
        
        #expect(await connecting.value.error == .cancelled)
        try await eventually { api.disconnectServiceTokenReceivedArguments?.token == ServiceSecret("late") }
        #expect(store.connections.isEmpty)
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .failed)
    }
    
    @Test
    func paymentRequestTakesPrecedenceOverARefresh() async throws {
        let cardAnswers = Pending<Result<ServiceCardSnapshot, ServiceCardsError>>()
        let paymentAnswers = Pending<Result<ServicePayment, ServiceCardsError>>()
        api.cardRefServiceTokenClosure = { _, _, _ in await cardAnswers.wait() }
        api.paymentRefServiceTokenClosure = { _, _, _ in await paymentAnswers.wait() }
        let cards = try makeCards(connected: true)
        
        cards.refresh(message())
        try await eventually { cardAnswers.count == 1 }
        let payment = Task { await cards.payment(for: message()) }
        try await eventually { paymentAnswers.count == 1 }
        #expect(!cards.presentation(of: message()).isRefreshing)
        #expect(await cards.paymentCode(for: message(), option: "all", minor: 1) == .failure(.cancelled))
        
        cardAnswers.answerAll(.success(Self.snapshot(pay: .portal)))
        cards.refresh(message())
        await settle()
        #expect(cards.presentation(of: message()).status == .connected(asOf: nil, hasFailed: false))
        #expect(api.cardRefServiceTokenCallsCount == 1)
        
        try paymentAnswers.answerAll(.success(Self.payment()))
        #expect(await payment.value.isSuccess)
        try await eventually { cardAnswers.count == 1 }
        #expect(api.cardRefServiceTokenCallsCount == 2, "The deferred refresh must run once after the payment request.")
        cardAnswers.answerAll(.success(Self.snapshot()))
        try await eventually { cards.presentation(of: message()).payAction == .paymentSheet }
    }
    
    @Test
    func refreshIsDeferredUntilTheCodeRequestCompletes() async throws {
        let answers = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await answers.wait() }
        let cards = try makeCards(connected: true)
        
        let code = Task { await cards.paymentCode(for: message(), option: "all", minor: 1) }
        try await eventually { answers.count == 1 }
        cards.paymentSheetClosed(for: message())
        await settle()
        #expect(!api.cardRefServiceTokenCalled)
        
        answers.answerAll(.failure(.unavailable))
        _ = await code.value
        try await eventually { api.cardRefServiceTokenCallsCount == 1 }
    }
    
    @Test
    func paymentFailuresUpdateTheCardStatus() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        api.cardRefServiceTokenClosure = { _, _, _ in .failure(.notFound) }
        api.paymentSheetServiceTokenReturnValue = .failure(.notFound)
        #expect(await cards.paymentSheet(for: message()) == .failure(.notFound))
        #expect(cards.presentation(of: message()).payAction == .paymentSheet, "The payment sheet endpoint is not specific to a card.")
        
        api.paymentRefServiceTokenReturnValue = .failure(.notFound)
        #expect(await cards.payment(for: message()) == .failure(.notFound))
        #expect(cards.presentation(of: message()).status == .unavailable)
        
        api.paymentSheetServiceTokenReturnValue = .failure(.notConnected)
        #expect(await cards.paymentSheet(for: message()) == .failure(.notConnected))
        #expect(cards.presentation(of: message()).status == .notConnected)
        #expect(store.connections.isEmpty)
    }
    
    @Test
    func appChoicesAreStoredWithTheConnection() throws {
        let cards = try makeCards(connected: true)
        #expect(cards.lastUsedAppID(for: message()) == nil)
        cards.setLastUsedAppID("app1", for: message())
        #expect(cards.lastUsedAppID(for: message()) == "app1")
        #expect(store.connections[userID]?[service]?.lastUsedAppID == "app1")
        
        cards.setChosenTargetID("app1b", appID: "app1", for: message())
        #expect(cards.chosenTargetIDs(for: message()) == ["app1": "app1b"])
        #expect(store.connections[userID]?[service]?.chosenTargetIDs == ["app1": "app1b"])
        
        cards.signOut()
        cards.setLastUsedAppID("app1", for: message())
        cards.setChosenTargetID("app1b", appID: "app1", for: message())
        #expect(cards.lastUsedAppID(for: message()) == nil)
        #expect(cards.chosenTargetIDs(for: message()).isEmpty)
        #expect(store.connections.isEmpty)
    }
    
    @Test
    func signOutRemovesConnectionsImmediately() async throws {
        let pending = Pending<Void>()
        api.disconnectServiceTokenClosure = { _, _ in await pending.wait() }
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        
        cards.signOut()
        #expect(store.connections.isEmpty)
        #expect(cards.presentation(of: message()).status == .notConnected)
        
        try await eventually { pending.count == 1 }
        #expect(api.disconnectServiceTokenReceivedArguments?.token == ServiceSecret("token"))
        pending.answerAll(())
        
        cards.cardAppeared(message())
        foreground.send()
        await settle()
        #expect(!api.cardRefServiceTokenCalled)
        #expect(store.connections.isEmpty)
    }
    
    @Test
    func responsesAfterSignOutAreDiscarded() async throws {
        let cardAnswers = Pending<Result<ServiceCardSnapshot, ServiceCardsError>>()
        let paymentAnswers = Pending<Result<ServicePayment, ServiceCardsError>>()
        api.cardRefServiceTokenClosure = { _, _, _ in await cardAnswers.wait() }
        api.paymentRefServiceTokenClosure = { _, _, _ in await paymentAnswers.wait() }
        let cards = try makeCards(connected: true)
        
        cards.cardAppeared(message())
        let payment = Task { await cards.payment(for: message(ref: "drawing")) }
        try await eventually { cardAnswers.count == 1 && paymentAnswers.count == 1 }
        cards.signOut()
        cardAnswers.answerAll(.success(Self.snapshot()))
        try paymentAnswers.answerAll(.success(Self.payment()))
        
        #expect(await payment.value == .failure(.notConnected))
        await settle()
        #expect(store.connections.isEmpty)
        #expect(cards.presentation(of: message()) == .init(content: message().card.content, status: .notConnected, isRefreshing: false, payAction: .connect))
    }
    
    @Test
    func unauthorizedResponseForAnOldTokenKeepsTheNewConnection() async throws {
        let answers = Pending<Result<ServicePaymentSheet, ServiceCardsError>>()
        api.paymentSheetServiceTokenClosure = { _, _ in await answers.wait() }
        let cards = try makeCards(connected: true)
        
        let sheet = Task { await cards.paymentSheet(for: message()) }
        try await eventually { answers.count == 1 }
        api.connectServiceCodeVerifierReturnValue = .success(ServiceConnectionGrant(token: ServiceSecret("new"), expiresIn: 1000))
        #expect(await cards.connect(to: message().source, presenter: presenter).isSuccess)
        answers.answerAll(.failure(.notConnected))
        
        #expect(await sheet.value == .failure(.notConnected))
        #expect(store.connections[userID]?[service]?.token == ServiceSecret("new"))
    }
    
    @Test
    func leavingTheLastRoomRemovesTheConnection() async throws {
        let second = "!second:example.org"
        let cards = try makeCards(approvedRoomIDs: [Self.roomID, second], connected: true, sources: [message().source, message(roomID: second).source])
        
        leftRooms.ids = [second]
        rooms.send([Self.roomID])
        try await eventually { store.connections[userID]?[service]?.sources == [message().source] }
        #expect(cards.presentation(of: message()).status == .connected(asOf: nil, hasFailed: false))
        
        // The room is missing from the list, but the user has not left it.
        rooms.send([])
        await settle()
        #expect(store.connections[userID]?[service] != nil)
        
        leftRooms.ids = [second, Self.roomID]
        rooms.send([])
        try await eventually { store.connections.isEmpty }
        #expect(cards.presentation(of: message()).status == .notConnected)
    }
    
    @Test
    func approvedCardInAnotherRoomKeepsTheConnection() async throws {
        let second = "!second:example.org"
        let cards = try makeCards(approvedRoomIDs: [Self.roomID, second], connected: true)
        cards.cardAppeared(message(roomID: second))
        #expect(store.connections[userID]?[service]?.sources == [message().source, message(roomID: second).source])
        
        leftRooms.ids = [Self.roomID]
        rooms.send([second])
        try await eventually { store.connections[userID]?[service]?.sources == [message(roomID: second).source] }
    }
    
    @Test
    func removesConnectionWithoutApproval() throws {
        let connection = connection(sources: [message().source])
        try store.setConnections([service: connection], forUserID: userID)
        #expect(try makeCards(approvedRoomIDs: ["!other:example.org"]).presentation(of: message()).status == .notConnected)
        #expect(store.connections.isEmpty)
        
        try store.setConnections([service: connection], forUserID: userID)
        _ = try makeCards(approvedRoomIDs: [])
        #expect(store.connections.isEmpty)
    }
    
    @Test
    func localExpiryDateDoesNotEndTheConnection() async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        clock.advance(by: 1000)
        cards.cardAppeared(message())
        await settle()
        #expect(api.cardRefServiceTokenCalled)
        #expect(cards.presentation(of: message()).status != .notConnected)
        #expect(!store.connections.isEmpty)
    }
    
    @Test(arguments: [true, false])
    func requestsContinueAfterTheLocalExpiryDate(isPaying: Bool) async throws {
        let cards = try makeCards(connected: true, saved: Self.snapshot())
        cards.cardAppeared(message())
        await settle()
        let reads = api.cardRefServiceTokenCallsCount
        clock.advance(by: 1000)
        
        if isPaying {
            api.paymentRefServiceTokenReturnValue = .failure(.notFound)
            _ = await cards.payment(for: message())
            #expect(api.paymentRefServiceTokenCalled)
        } else {
            cards.refresh(message())
            await settle()
            #expect(api.cardRefServiceTokenCallsCount > reads)
        }
        #expect(cards.presentation(of: message()).status != .notConnected)
        #expect(!store.connections.isEmpty)
    }
    
    @Test
    func signOutKeepsTheConnectionsOfOtherAccounts() throws {
        let other = "@other-account:example.org"
        try store.setConnections([service: connection(sources: [message().source])], forUserID: other)
        let cards = try makeCards(connected: true)
        cards.signOut()
        #expect(store.connections.keys.sorted() == [other])
    }
    
    /// Storage format of earlier builds, which must remain decodable.
    private static let savedByAnEarlierBuild = #"{"https://craft.example.org":{"token":{"value":"saved-token"},"expiresAt":788918400,"#
        + #""sources":[{"senderID":"@craft:example.org","service":"https://craft.example.org","roomID":"!craft:example.org"}],"#
        + #""snapshots":{},"chosenTargetIDs":{}}}"#
    
    @Test
    func keychainStoreDecodesConnectionsFromEarlierBuilds() throws {
        let (store, keychain) = Self.keychainStore()
        defer { try? store.removeAll() }
        try keychain.set(Data(Self.savedByAnEarlierBuild.utf8), key: userID)
        
        let connection = try #require(try store.connections(forUserID: userID)[service])
        #expect(connection.token == ServiceSecret("saved-token"))
        #expect(connection.sources == [ServiceCardSource(senderID: "@craft:example.org", service: service, roomID: "!craft:example.org")])
    }
    
    @Test
    func keychainStoreRecoversConnectionWithUndecodableSnapshots() throws {
        let (store, keychain) = Self.keychainStore()
        defer { try? store.removeAll() }
        let unreadable = Self.savedByAnEarlierBuild.replacingOccurrences(of: #""snapshots":{}"#,
                                                                         with: #""snapshots":{"pottery":{"snapshot":{"pay":"later"},"receivedAt":0}}"#)
        try keychain.set(Data(unreadable.utf8), key: userID)
        
        let connection = try #require(try store.connections(forUserID: userID)[service])
        #expect(connection.token == ServiceSecret("saved-token"))
        #expect(connection.snapshots.isEmpty)
        let saved = try #require(try keychain.getData(userID))
        #expect(try JSONDecoder().decode([String: ServiceConnection].self, from: saved)[service] == connection, "The recovered connection must be written back to the Keychain.")
    }
    
    @Test
    func keychainStorePersistsSnapshots() throws {
        let store = Self.keychainStore().store
        defer { try? store.removeAll() }
        let saved = connection(sources: [message().source], saved: Self.snapshot())
        try store.setConnections([service: saved], forUserID: userID)
        
        #expect(try Self.keychainStore().store.connections(forUserID: userID)[service] == saved)
    }
    
    @Test
    func lockedDeviceDoesNotOverwriteStoredConnections() async throws {
        try store.setConnections([service: connection(sources: [message().source], saved: Self.snapshot())], forUserID: userID)
        store.error = StoreError.locked
        let cards = try makeCards()
        #expect(cards.presentation(of: message()).status == .notConnected)
        #expect(await cards.connect(to: message().source, presenter: presenter).error == .failed, "Connecting must fail because saving would overwrite the stored connections.")
        
        store.error = nil
        foreground.send()
        #expect(cards.presentation(of: message()).status == .connected(asOf: Self.snapshot().asOf, hasFailed: false))
    }
    
    @Test
    func storedValuesAreRestoredAfterRelaunch() throws {
        _ = try makeCards(connected: true, saved: Self.snapshot())
        let relaunched = try makeCards()
        #expect(relaunched.presentation(of: message()).content == Self.snapshot().content)
    }
    
    @Test
    func evictsTheOldestSnapshots() async throws {
        let cards = try makeCards(connected: true)
        for index in 0..<30 {
            clock.advance(by: 1)
            cards.refresh(message(ref: "card-\(index)"))
            await settle()
        }
        let refs = try #require(store.connections[userID]?[service]?.snapshots.keys)
        #expect(refs.count == 24)
        #expect(refs.contains("card-29"))
        #expect(!refs.contains("card-5"))
    }
    
    @Test
    func connectionRoundTripsThroughJSON() throws {
        let connection = connection(sources: [message().source], saved: Self.snapshot())
        let decoded = try JSONDecoder().decode(ServiceConnection.self, from: JSONEncoder().encode(connection))
        #expect(decoded == connection)
        #expect(!"\(connection)".contains("\"token\""), "The description must not contain the token.")
    }
    
    private enum StoreError: Error { case locked }
    
    private final class Clock {
        private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)
        
        func read() -> Date {
            now
        }
        
        func advance(by seconds: TimeInterval) {
            now += seconds
        }
    }
    
    private final class LeftRooms {
        var ids: Set<String> = []
    }
    
    private final class Pending<Value: Sendable> {
        private var continuations: [CheckedContinuation<Value, Never>] = []
        
        var count: Int {
            continuations.count
        }
        
        func wait() async -> Value {
            await withCheckedContinuation { continuations.append($0) }
        }
        
        func answerAll(_ value: Value) {
            let waiting = continuations
            continuations = []
            waiting.forEach { $0.resume(returning: value) }
        }
    }
    
    private nonisolated static let roomID = "!room:example.org"
    
    private func makeCards(approvedRoomIDs: [String] = [ServiceCardsTests.roomID],
                           connected: Bool = false,
                           saved snapshot: ServiceCardSnapshot? = nil,
                           sources: Set<ServiceCardSource>? = nil) throws -> ServiceCards {
        if connected {
            try store.setConnections([service: connection(sources: sources ?? [message().source], saved: snapshot)], forUserID: userID)
        }
        let approvals = approvedRoomIDs.map { ServiceCardApprovedList.hash(senderID: message().source.senderID, service: service, roomID: $0) }
        return ServiceCards(userID: userID,
                            approvals: ServiceCardApprovedList(approvals.joined(separator: ",")),
                            api: api,
                            store: store,
                            joinedRoomIDsPublisher: rooms.eraseToAnyPublisher(),
                            hasLeftRoom: { [leftRooms] in leftRooms.ids.contains($0) },
                            foregroundPublisher: foreground.eraseToAnyPublisher(),
                            now: clock.read)
    }
    
    private func connection(sources: Set<ServiceCardSource>, saved snapshot: ServiceCardSnapshot? = nil) -> ServiceConnection {
        ServiceConnection(token: ServiceSecret("token"),
                          expiresAt: clock.now.addingTimeInterval(1000),
                          sources: sources,
                          snapshots: snapshot.map { ["pottery": .init(snapshot: $0, receivedAt: clock.now)] } ?? [:])
    }
    
    private static func keychainStore() -> (store: ServiceCardsStore, keychain: Keychain) {
        let name = InfoPlistReader.main.baseBundleIdentifier + ".keychain.service-cards.tests"
        let group = InfoPlistReader.main.keychainAccessGroupIdentifier
        return (ServiceCardsStore(service: name, accessGroup: group),
                Keychain(service: name, accessGroup: group).synchronizable(false).accessibility(.whenUnlockedThisDeviceOnly))
    }
    
    private func message(ref: String? = "pottery",
                         pay: String? = "https://craft.example.org/book/pottery",
                         roomID: String = ServiceCardsTests.roomID) -> ServiceCardMessage {
        ServiceCardMessage(source: ServiceCardSource(senderID: "@craft:example.org", service: service, roomID: roomID),
                           card: ServiceCard(service: service, ref: ref, replacement: .body, eyebrow: nil, content: Self.content(title: "From the message"), pay: pay))
    }
    
    private nonisolated static func content(title: String) -> ServiceCardContent {
        ServiceCardContent(title: title, caption: nil, value: nil, status: nil, progress: nil, progressText: nil, rows: [], note: nil)
    }
    
    private nonisolated static func snapshot(pay: ServiceCardSnapshot.PayMode = .sheet, refreshAfter: TimeInterval = 300) -> ServiceCardSnapshot {
        ServiceCardSnapshot(content: content(title: "Live"), pay: pay, asOf: Date(timeIntervalSince1970: 1_700_000_000), refreshAfter: refreshAfter)
    }
    
    private nonisolated static let afterTheAnswer = snapshot().asOf.addingTimeInterval(60)
    
    private nonisolated static func payment() throws -> ServicePayment {
        try ServicePayment(ServiceCardObject(ServicePaymentFixtures.payment, field: "answer"))
    }
    
    private nonisolated static func returnURL(for url: URL) -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "https://gua.global/connect/return?code=code&state=\(state)") ?? url
    }
    
    /// Relies on all tested code running on the main actor.
    private func settle() async {
        for _ in 0..<50 {
            await Task.yield()
        }
    }
    
    private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 where !condition() {
            await Task.yield()
        }
        try #require(condition(), sourceLocation: sourceLocation)
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self {
            true
        } else {
            false
        }
    }
    
    var error: Failure? {
        if case .failure(let error) = self {
            error
        } else {
            nil
        }
    }
}

private extension ServiceCards {
    /// Uses a timestamp older than every response, which does not indicate a newer change.
    func cardAppeared(_ message: ServiceCardMessage) {
        cardAppeared(message, sentAt: .distantPast)
    }
}
