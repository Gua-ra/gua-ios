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

struct ServiceCardInteractionHandlerTests {
    private let api = ServiceCardsAPIMock()
    private let presenter = ServiceConnectPresenterMock()
    private let received = Received()
    private let serviceCards: ServiceCards
    private let handler: ServiceCardInteractionHandler
    
    private let message = ServiceCardMessage(source: .init(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org"),
                                             card: .init(service: "https://craft.example.org",
                                                         ref: "pottery",
                                                         replacement: .body,
                                                         eyebrow: nil,
                                                         content: content,
                                                         pay: "https://craft.example.org/pay"))
    private let links = ServiceCardLinks(pay: "https://craft.example.org/pay", details: "https://craft.example.org/pottery")
    
    init() {
        api.connectServiceCodeVerifierReturnValue = .success(ServiceConnectionGrant(token: ServiceSecret("token"), expiresIn: 1000))
        api.cardRefServiceTokenReturnValue = .success(Self.snapshot(pay: .sheet))
        api.paymentSheetServiceTokenReturnValue = .success(.mock)
        api.paymentRefServiceTokenReturnValue = .success(.mock())
        api.paymentCodeRefOptionMinorServiceTokenReturnValue = .success(.code(.mock()))
        presenter.presentClosure = { .success(Self.returnURL(for: $0)) }
        
        let source = message.source
        serviceCards = ServiceCards(userID: "@me:example.org",
                                    approvals: ServiceCardApprovedList(ServiceCardApprovedList.hash(senderID: source.senderID, service: source.service, roomID: source.roomID)),
                                    api: api,
                                    store: InMemoryServiceCardsStore(),
                                    joinedRoomIDsPublisher: Empty().eraseToAnyPublisher(),
                                    hasLeftRoom: { _ in false },
                                    foregroundPublisher: Empty().eraseToAnyPublisher())
        handler = ServiceCardInteractionHandler(serviceCards: serviceCards,
                                                makeConnectPresenter: { [presenter] _ in presenter },
                                                canSendReceipt: { true })
        handler.actions
            .sink { [received] in received.add($0) }
            .store(in: &received.cancellables)
        handler.process(.appeared(message, sentAt: .now))
    }
    
    // MARK: - Connecting
    
    @Test
    func payingWithoutAConnectionAsksFirst() throws {
        handler.process(.pay(message, links))
        let sheet = try #require(received.connectSheet)
        #expect(sheet.state.purpose == .pay)
        #expect(sheet.state.host == "craft.example.org")
        #expect(!presenter.presentCalled, "The service's page only opens after a yes.")
    }
    
    @Test
    func signingInToPayGoesOnToThePayment() async throws {
        handler.process(.pay(message, links))
        try #require(received.connectSheet).context.send(viewAction: .signIn)
        try await eventually { received.paymentSheet != nil }
        #expect(serviceCards.presentation(of: message).payAction == .paymentSheet)
        #expect(received.openedURLs.isEmpty)
    }
    
    @Test(arguments: [ServiceCardSnapshot.PayMode.portal, .hidden])
    func signingInNeverOpensWhatTheServiceDoesNotOffer(pay: ServiceCardSnapshot.PayMode) async throws {
        api.cardRefServiceTokenReturnValue = .success(Self.snapshot(pay: pay))
        handler.process(.pay(message, links))
        try #require(received.connectSheet).context.send(viewAction: .signIn)
        try await eventually { received.isClosed }
        #expect(received.paymentSheet == nil)
        #expect(received.openedURLs.isEmpty)
    }
    
    @Test
    func signingInToSeeTheValuesOnlyClosesTheSheet() async throws {
        handler.process(.connect(message, links))
        let sheet = try #require(received.connectSheet)
        #expect(sheet.state.purpose == .seeValues)
        
        sheet.context.send(viewAction: .signIn)
        try await eventually { received.isClosed }
        try await eventually { serviceCards.presentation(of: message).content == Self.content }
        #expect(received.paymentSheet == nil)
    }
    
    @Test
    func closingTheSheetWhileSigningInPresentsNothingLater() async throws {
        let answers = Pending<Result<ServiceCardSnapshot, ServiceCardsError>>()
        api.cardRefServiceTokenClosure = { _, _, _ in await answers.wait() }
        handler.process(.pay(message, links))
        try #require(received.connectSheet).context.send(viewAction: .signIn)
        try await eventually { answers.count == 1 }
        
        handler.process(.sheetDismissed)
        answers.answerAll(.success(Self.snapshot(pay: .sheet)))
        await settle()
        #expect(received.paymentSheet == nil)
    }
    
    @Test
    func thePortalNeedsNoConnection() throws {
        handler.process(.pay(message, links))
        try #require(received.connectSheet).context.send(viewAction: .openPortal)
        #expect(received.isClosed)
        #expect(received.openedURLs == ["https://craft.example.org/pay"])
        
        handler.process(.connect(message, links))
        try #require(received.connectSheet).context.send(viewAction: .openPortal)
        #expect(received.openedURLs.last == "https://craft.example.org/pottery")
    }
    
    // MARK: - Paying
    
    @Test
    func theLiveAnswerDecidesWhatPayingDoes() async throws {
        try await connect()
        handler.process(.pay(message, links))
        #expect(received.paymentSheet != nil)
        
        for (pay, urls) in [(ServiceCardSnapshot.PayMode.hidden, [URL]()), (.portal, ["https://craft.example.org/pay"])] {
            handler.process(.sheetDismissed)
            await settle()
            received.reset()
            api.cardRefServiceTokenReturnValue = .success(Self.snapshot(pay: pay))
            handler.process(.refresh(message))
            await serviceCards.waitForRefresh(of: message)
            
            handler.process(.pay(message, links))
            #expect(received.paymentSheet == nil)
            #expect(received.openedURLs == urls)
        }
    }
    
    @Test
    func thePickerOpensOnceTheSheetIsGone() async throws {
        try await connect()
        handler.process(.pay(message, links))
        try #require(received.paymentSheet).context.send(viewAction: .sendReceipt(.file))
        #expect(received.isClosed)
        #expect(received.attachments.isEmpty)
        
        handler.process(.sheetDismissed)
        #expect(received.attachments == [.file])
        #expect(received.attachmentLanguages == [nil], "Without a language the pickers follow the app.")
        handler.process(.sheetDismissed)
        #expect(received.attachments == [.file])
    }
    
    @Test
    func aReceiptKeepsTheLanguageOfItsCard() async throws {
        try await connect()
        var portuguese = message
        portuguese.locale = ServiceLocale("pt-BR")
        handler.process(.pay(portuguese, links))
        try #require(received.paymentSheet).context.send(viewAction: .sendReceipt(.camera))
        handler.process(.sheetDismissed)
        
        #expect(received.attachments == [.camera])
        #expect(received.attachmentLanguages == [ServiceLocale("pt-BR")])
    }
    
    @Test
    func aPaymentReplacedWhileItClosesIsOver() async throws {
        try await connect()
        handler.process(.pay(message, links))
        let sheet = try #require(received.paymentSheet)
        try await eventually { sheet.state.step == .choose }
        sheet.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { sheet.state.code != nil }
        sheet.context.send(viewAction: .sendReceipt(.file))
        
        handler.process(.pay(message, links))
        #expect(received.paymentSheet !== sheet)
        #expect(sheet.state.code == nil)
        handler.process(.sheetDismissed)
        #expect(received.attachments.isEmpty, "The person went on to pay instead.")
    }
    
    @Test
    func closingThePaymentReadsTheCardAgain() async throws {
        try await connect()
        handler.process(.pay(message, links))
        let sheet = try #require(received.paymentSheet)
        try await eventually { sheet.state.step == .choose }
        await settle()
        let reads = api.cardRefServiceTokenCallsCount
        
        handler.process(.sheetDismissed)
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == reads + 1)
    }
    
    @Test
    func aPaymentWithoutTextsOpensThePortal() async throws {
        try await connect()
        api.paymentSheetServiceTokenReturnValue = .failure(.invalidAnswer)
        handler.process(.pay(message, links))
        try await eventually { received.isClosed }
        #expect(received.openedURLs == ["https://craft.example.org/pay"])
    }
    
    // MARK: - Private
    
    private final class Received {
        private(set) var connectSheet: ServiceConnectSheetViewModel?
        private(set) var paymentSheet: ServicePaymentScreenViewModel?
        private(set) var isClosed = false
        private(set) var openedURLs: [URL] = []
        private(set) var attachments: [ComposerAttachmentType] = []
        private(set) var attachmentLanguages: [ServiceLocale?] = []
        var cancellables: Set<AnyCancellable> = []
        
        func add(_ action: ServiceCardInteractionHandlerAction) {
            switch action {
            case .present(.connect(let viewModel)):
                connectSheet = viewModel
                isClosed = false
            case .present(.payment(let viewModel)):
                paymentSheet = viewModel
                isClosed = false
            case .present(nil):
                isClosed = true
            case .openPortal(let url):
                openedURLs.append(url)
            case .attach(let attachment, let language):
                attachments.append(attachment)
                attachmentLanguages.append(language)
            }
        }
        
        func reset() {
            connectSheet = nil
            paymentSheet = nil
            isClosed = false
            openedURLs = []
        }
    }
    
    /// Requests that wait until the test answers them.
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
    
    private nonisolated static let content = ServiceCardContent(title: "Pottery class", caption: nil, value: nil, status: nil, progress: nil, progressText: nil, rows: [], note: nil)
    
    private nonisolated static func snapshot(pay: ServiceCardSnapshot.PayMode) -> ServiceCardSnapshot {
        ServiceCardSnapshot(content: content, pay: pay, asOf: Date(timeIntervalSince1970: 1_700_000_000), refreshAfter: 300)
    }
    
    private nonisolated static func returnURL(for url: URL) -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "https://gua.global/connect/return?code=code&state=\(state)") ?? url
    }
    
    private func connect() async throws {
        try await serviceCards.connect(to: message.source, presenter: presenter).get()
        await serviceCards.waitForRefresh(of: message)
    }
    
    /// Everything in these tests runs on the main actor, so yielding lets all started work reach its next wait.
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
