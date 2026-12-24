//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing
import UIKit

struct ServicePaymentScreenViewModelTests {
    private let api = ServiceCardsAPIMock()
    private let opener = ServiceURLOpenerMock()
    private let pasteboard = ServicePaymentPasteboardMock()
    private let notificationCenter = NotificationCenter()
    private let clock = Clock()
    private let actions = Actions()
    private let serviceCards: ServiceCards
    
    private let message = ServiceCardMessage(source: .init(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org"),
                                             card: .init(service: "https://craft.example.org",
                                                         ref: "pottery",
                                                         replacement: .body,
                                                         eyebrow: nil,
                                                         content: .init(title: "Pottery class", caption: nil, value: nil, status: nil, progress: nil, progressText: nil, rows: [], note: nil),
                                                         pay: "https://craft.example.org/pay"))
    
    init() {
        api.cardRefServiceTokenReturnValue = .failure(.unavailable)
        api.paymentSheetServiceTokenReturnValue = .success(.mock)
        api.paymentRefServiceTokenReturnValue = .success(.mock())
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor))) }
        opener.openUniversalLinksOnlyReturnValue = true
        pasteboard.copyExpirationDateReturnValue = true
        
        let source = message.source
        serviceCards = ServiceCards(userID: "@me:example.org",
                                    approvals: ServiceCardApprovedList(ServiceCardApprovedList.hash(senderID: source.senderID, service: source.service, roomID: source.roomID)),
                                    api: api,
                                    store: InMemoryServiceCardsStore(["@me:example.org": [source.service: .init(token: ServiceSecret("token"),
                                                                                                                expiresAt: .distantFuture,
                                                                                                                sources: [source])]]),
                                    joinedRoomIDsPublisher: Empty().eraseToAnyPublisher(),
                                    hasLeftRoom: { _ in false },
                                    foregroundPublisher: Empty().eraseToAnyPublisher())
    }
    
    // MARK: - Reading
    
    @Test
    func opensAtTheChoice() async throws {
        let viewModel = makeViewModel()
        #expect(viewModel.state.step == .loading)
        #expect(viewModel.state.cardTitle == "Pottery class")
        
        try await eventually { viewModel.state.step == .choose }
        #expect(viewModel.state.payment?.options.count == 4)
        #expect(viewModel.state.selectedOption == nil)
        #expect(viewModel.state.code == nil)
        #expect(viewModel.state.readAt == clock.now)
        #expect(!viewModel.state.canGoBack)
    }
    
    @Test
    func theTextsArriveBeforeTheAmounts() async throws {
        let payments = Pending<Result<ServicePayment, ServiceCardsError>>()
        api.paymentRefServiceTokenClosure = { _, _, _ in await payments.wait() }
        let viewModel = makeViewModel()
        
        try await eventually { viewModel.state.sheet != nil && payments.count == 1 }
        #expect(viewModel.state.step == .loading)
        
        payments.answerAll(.success(.mock()))
        try await eventually { viewModel.state.step == .choose }
    }
    
    @Test
    func aFailedReadCanBeRetried() async throws {
        api.paymentRefServiceTokenReturnValue = .failure(.unavailable)
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .unavailable }
        #expect(viewModel.state.sheet != nil)
        
        api.paymentRefServiceTokenReturnValue = .success(.mock())
        viewModel.context.send(viewAction: .retry)
        #expect(viewModel.state.step == .loading)
        try await eventually { viewModel.state.step == .choose }
        #expect(api.paymentSheetServiceTokenCallsCount == 1, "The texts are read once per opening.")
        #expect(actions.received.isEmpty)
    }
    
    @Test
    func withoutTextsThereIsStillARetry() async throws {
        api.paymentSheetServiceTokenReturnValue = .failure(.unavailable)
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .unavailable }
        #expect(viewModel.state.sheet == nil)
        
        api.paymentSheetServiceTokenReturnValue = .success(.mock)
        viewModel.context.send(viewAction: .retry)
        try await eventually { viewModel.state.step == .choose }
    }
    
    @Test(arguments: [ServiceCardsError.invalidAnswer, .notFound, .rejected(status: 403)])
    func aSheetThatCannotBeUsedOpensThePortal(error: ServiceCardsError) async throws {
        api.paymentSheetServiceTokenReturnValue = .failure(error)
        let viewModel = makeViewModel()
        try await eventually { !actions.received.isEmpty }
        #expect(actions.received == [.openPortal(.payment)])
        #expect(viewModel.state.step == .loading)
    }
    
    @Test(arguments: [ServiceCardsError.notConnected, .notFound])
    func theCardExplainsWhatEndedTheSheet(error: ServiceCardsError) async throws {
        api.paymentRefServiceTokenReturnValue = .failure(error)
        let viewModel = makeViewModel()
        try await eventually { !actions.received.isEmpty }
        #expect(actions.received == [.dismiss])
        #expect(viewModel.state.payment == nil)
    }
    
    @Test(arguments: [ServicePayment.State.paid, .review])
    func nothingToPay(state: ServicePayment.State) async throws {
        api.paymentRefServiceTokenReturnValue = .success(.mock(state: state, message: "Nothing to pay"))
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .settled }
        
        viewModel.context.send(viewAction: .openPortal)
        #expect(actions.received == [.openPortal(.details)])
    }
    
    @Test
    func closingEndsTheRunningRequest() async throws {
        let sheets = Pending<Result<ServicePaymentSheet, ServiceCardsError>>()
        api.paymentSheetServiceTokenClosure = { _, _ in await sheets.wait() }
        let viewModel = makeViewModel()
        try await eventually { sheets.count == 1 }
        
        viewModel.context.send(viewAction: .close)
        sheets.answerAll(.failure(.notFound))
        await settle()
        #expect(actions.received == [.dismiss], "The portal must not open after the sheet was closed.")
    }
    
    // MARK: - Choosing
    
    @Test
    func aFixedAmountGoesStraightToItsCode() async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        #expect(viewModel.state.step == .pay)
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.details == nil)
        #expect(viewModel.state.canGoBack)
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.option == "child")
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.minor == 159_000)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(!pasteboard.copyExpirationDateCalled, "There is nothing to copy yet.")
        
        codes.answerAll(.success(.code(.mock())))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details == .init(.mock()))
        #expect(viewModel.state.copyState == .notCopied)
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test(arguments: [("", Int64?.none, false), ("0", nil, false), ("1.000,00", 100_000, false), ("1000", 100_000, false), ("1590.00", 159_000, false),
                      ("1590,01", nil, true), ("4.000", nil, true), ("1.0000", nil, false), ("abc", nil, false)])
    func aTypedAmountStaysWithinItsLimits(text: String, minor: Int64?, isTooHigh: Bool) async throws {
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        #expect(viewModel.state.step == .amount)
        
        viewModel.context.amount = text
        #expect(viewModel.state.selectedMinor == minor)
        #expect(viewModel.state.isTypedAmountTooHigh == isTooHigh)
        
        viewModel.context.send(viewAction: .confirmAmount)
        #expect(viewModel.state.step == (minor == nil ? .amount : .pay))
        await settle()
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.minor == minor)
    }
    
    @Test
    func aBalanceBelongsToItsCode() async throws {
        let viewModel = try await makeViewModelAtChoice()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, open: minor < 159_000 ? 159_000 : nil))) }
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details?.balance == .init(open: 159_000, after: 59000))
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        #expect(viewModel.state.details?.balance == .init(open: 159_000, after: 59000))
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .back)
        viewModel.context.amount = "1.590,00"
        viewModel.context.send(viewAction: .confirmAmount)
        #expect(viewModel.state.details == nil)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details == .init(.mock()), "Nothing is left open, so there is no balance to show.")
    }
    
    @Test(arguments: [true, false])
    func aSmallerTypedAmountKeepsRoomForItsBalance(answerHasBalance: Bool) async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.details == nil)
        #expect(viewModel.state.balanceRows == .init(balance: nil, widestMinor: 159_000), "Nothing may move when the answer comes.")
        
        codes.answerAll(.success(.code(.mock(minor: 100_000, open: answerHasBalance ? 159_000 : nil))))
        try await eventually { viewModel.state.code != nil }
        let expectedRows = answerHasBalance ? ServicePaymentScreenViewState.BalanceRows(balance: .init(open: 159_000, after: 59000), widestMinor: 159_000) : nil
        #expect(viewModel.state.balanceRows == expectedRows)
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        #expect(viewModel.state.balanceRows == expectedRows)
    }
    
    // The mock options are main actor statics, which test arguments cannot read, so the arguments name them.
    @Test(arguments: [(false, "", false), (true, "1.590,00", false), (true, "1.589,99", true)])
    func onlyATypedAmountBelowItsMaximumWaitsForABalance(typed: Bool, text: String, isWaiting: Bool) async throws {
        let option: ServicePayment.Option = typed ? .mockTyped : .mockChildTickets
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(option))
        viewModel.context.amount = text
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.step == .pay)
        #expect((viewModel.state.balanceRows != nil) == isWaiting)
    }
    
    @Test
    func theBalanceIsNotShownOnceThePersonMayHavePaid() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, open: 159_000))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        let balanceRows = ServicePaymentScreenViewState.BalanceRows(balance: .init(open: 159_000, after: 59000), widestMinor: 159_000)
        #expect(viewModel.state.balanceRows == balanceRows)
        
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 1)
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        #expect(viewModel.state.details?.balance != nil)
        #expect(viewModel.state.balanceRows == nil, "It would read like a balance in which the payment was recorded.")
        
        viewModel.context.send(viewAction: .notPaid)
        #expect(viewModel.state.balanceRows == balanceRows)
        
        leave(for: 1000)
        #expect(viewModel.state.step == .expired)
        #expect(viewModel.state.details?.balance != nil)
        #expect(viewModel.state.balanceRows == nil)
    }
    
    @Test
    func goingBack() async throws {
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "10"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        #expect(viewModel.state.step == .qrCode)
        viewModel.context.send(viewAction: .back)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.code != nil)
        
        viewModel.context.send(viewAction: .back)
        #expect(viewModel.state.step == .amount)
        #expect(viewModel.state.code == nil)
        #expect(viewModel.context.amount == "10")
        
        viewModel.context.send(viewAction: .back)
        #expect(viewModel.state.step == .choose)
        #expect(viewModel.state.selectedOption == nil)
    }
    
    @Test
    func theCardToPayFirstTakesThePlaceOfThisOne() async throws {
        let payFirst = ServicePayment.CardToPayFirst(ref: "drawing", text: "Drawing class fills up first", action: "Pay for Drawing class")
        api.paymentRefServiceTokenClosure = { ref, _, _ in .success(.mock(payFirst: ref == "pottery" ? payFirst : nil)) }
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .payFirstCard)
        #expect(viewModel.state.step == .pay, "It is only offered while choosing.")
        viewModel.context.send(viewAction: .back)
        
        viewModel.context.send(viewAction: .payFirstCard)
        #expect(viewModel.state.step == .loading)
        #expect(viewModel.state.payment == nil)
        #expect(viewModel.state.cardTitle == nil)
        try await eventually { viewModel.state.step == .choose }
        #expect(api.paymentRefServiceTokenReceivedArguments?.ref == "drawing")
        #expect(api.paymentSheetServiceTokenCallsCount == 1)
        #expect(viewModel.state.payment?.payFirst == nil)
        #expect(actions.received.isEmpty)
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.ref == "drawing")
        await settle()
        
        api.cardRefServiceTokenReceivedInvocations = []
        viewModel.stop()
        await settle()
        #expect(Set(api.cardRefServiceTokenReceivedInvocations.map(\.ref)) == ["drawing", "pottery"])
    }
    
    @Test
    func anAnswerForAnAbandonedChoiceIsIgnored() async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { codes.count == 1 }
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        await settle()
        #expect(api.paymentCodeRefOptionMinorServiceTokenCallsCount == 1, "The service takes one request per card at a time.")
        
        codes.answerAll(.success(.code(.mock())))
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.code == nil)
        #expect(viewModel.state.step == .pay)
        
        codes.answerAll(.success(.code(.mock(minor: 435_000))))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details?.minor == 435_000)
    }
    
    @Test
    func aLateCodeForAnAbandonedChoiceChangesNothing() async throws {
        try await expectNoEffect(ofLate: .success(.code(.mock())))
    }
    
    @Test
    func aLateConflictForAnAbandonedChoiceChangesNothing() async throws {
        try await expectNoEffect(ofLate: .success(.changed(message: "The price changed", payment: .mock(options: [.mockAllTickets]))))
    }
    
    @Test
    func aLateFailureOfAnAbandonedChoiceChangesNothing() async throws {
        try await expectNoEffect(ofLate: .failure(.unavailable))
    }
    
    // A code for another amount than the requested one is an invalid answer.
    @Test(arguments: [ServiceCardsError.unavailable, .invalidAnswer])
    func aFailedCodeIsRequestedAgain(error: ServiceCardsError) async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in .failure(error) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.step == .unavailable }
        #expect(viewModel.state.code == nil)
        viewModel.context.send(viewAction: .copyCode)
        #expect(!pasteboard.copyExpirationDateCalled)
        
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor))) }
        viewModel.context.send(viewAction: .retry)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.step == .pay)
        #expect(api.paymentRefServiceTokenCallsCount == 1)
    }
    
    // MARK: - Another amount
    
    @Test
    func aConflictAfterACopyWarnsUntilTheNewCodeIsCopied() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        
        let newOption = ServicePayment.Option(id: "child", label: "Child tickets", detail: "Before: R$ 1.590,00", note: nil, amount: .fixed(59000))
        try await meetConflict(viewModel, payment: .mock(options: [newOption]))
        #expect(viewModel.state.changeMessage == "The price changed")
        #expect(viewModel.state.payment?.options == [newOption])
        #expect(viewModel.state.selectedOption == nil)
        #expect(viewModel.state.code == nil)
        
        viewModel.context.send(viewAction: .select(newOption))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.copyState == .notCopied)
        #expect(viewModel.state.amountNotice == .changed(earlierMinor: 159_000))
        #expect(viewModel.state.amountNoticeText?.contains("1.590,00") == true)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.amountNotice == nil, "The pasteboard now holds the new code.")
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther, "The conflict was about the code before.")
    }
    
    @Test
    func aConflictWarnsOnlyBesideAnotherAmount() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        try await meetConflict(viewModel)
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .changed(earlierMinor: 159_000))
    }
    
    @Test
    func aConflictBeforeAnyCopyLeavesNoNotice() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .back)
        try await meetConflict(viewModel)
        
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test
    func aConflictCanAlsoEndThePayment() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in .success(.changed(message: "It is paid", payment: .mock(state: .paid))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.step == .settled }
    }
    
    @Test
    func choosingAnotherAmountAfterACopyIsNoWarning() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        #expect(viewModel.state.amountNotice == nil, "There is no new code to copy yet.")
        
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther)
        #expect(viewModel.state.amountNoticeText == "You chose another amount. Copy the new code before you open the bank.")
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test
    func aServiceWithoutTheTextShowsNoNoticeForAChosenAmount() async throws {
        api.paymentSheetServiceTokenReturnValue = try .success(ServicePaymentSheet(ServiceCardObject(ServicePaymentFixtures.sheet, field: "answer")))
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNoticeText == nil)
    }
    
    @Test
    func theSameAmountAgainHasNoNotice() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.590,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil, "Another option for the same amount is no other amount.")
    }
    
    @Test
    func aCodeOnlyShownAsAQRCodeWasNotCopied() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .payWithOtherDevice)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test(arguments: [true, false])
    func aFailedCopyCountsOnceTheCodeWasOnScreen(isCodeShown: Bool) async throws {
        pasteboard.copyExpirationDateReturnValue = false
        let notice: ServicePaymentScreenViewState.AmountNotice? = isCodeShown ? .selectedOther : nil
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        if isCodeShown {
            viewModel.context.send(viewAction: .toggleCode)
        }
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == notice)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.amountNotice == notice, "The new code was not copied.")
    }
    
    @Test
    func aFailedCopyCountsForACodeThatWasOnScreenBefore() async throws {
        pasteboard.copyExpirationDateReturnValue = false
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .payWithOtherDevice)
        viewModel.context.send(viewAction: .toggleCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther)
    }
    
    @Test
    func everyRequestInvalidatesTheCopiedCode() async throws {
        let viewModel = try await makeViewModelCopied()
        #expect(viewModel.state.copyState == .copied)
        
        viewModel.context.send(viewAction: .back)
        #expect(pasteboard.clearCallsCount == 1, "Going back changes nothing yet.")
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        #expect(pasteboard.clearCallsCount == 2, "The same payment gets a new code too.")
        #expect(viewModel.state.copyState == .notCopied)
        
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.copyState == .notCopied)
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
    }
    
    @Test
    func aCodeFromAnEarlierSheetIsCleared() async throws {
        let earlierViewModel = try await makeViewModelAtCode()
        earlierViewModel.context.send(viewAction: .copyCode)
        earlierViewModel.stop()
        let clears = pasteboard.clearCallsCount
        
        let viewModel = try await makeViewModelAtChoice()
        #expect(pasteboard.clearCallsCount == clears, "The person may only look.")
        viewModel.context.send(viewAction: .select(.mockTyped))
        #expect(pasteboard.clearCallsCount == clears)
        viewModel.context.amount = "10"
        viewModel.context.send(viewAction: .confirmAmount)
        #expect(pasteboard.clearCallsCount == clears + 1)
    }
    
    // MARK: - Copying
    
    @Test
    func theCopyExpiresWithTheCode() async throws {
        let viewModel = try await makeViewModelAtCode()
        let expirationDate = clock.now.addingTimeInterval(900)
        clock.advance(by: 100)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(pasteboard.copyExpirationDateReceivedArguments?.code == ServicePaymentCode.mock().code)
        #expect(pasteboard.copyExpirationDateReceivedArguments?.expirationDate == expirationDate)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(pasteboard.copyExpirationDateCallsCount == 2)
        #expect(viewModel.state.copyState == .copied)
    }
    
    @Test
    func aFailedCopyLeavesTheBankToThePerson() async throws {
        pasteboard.copyExpirationDateReturnValue = false
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.copyState == .failed)
        #expect(!viewModel.state.hasCodeToPaste)
        clock.advance(by: 2)
        
        viewModel.context.send(viewAction: .toggleCode)
        viewModel.context.send(viewAction: .toggleCode)
        #expect(!viewModel.state.isCodeShown)
        #expect(viewModel.state.hasCodeToPaste, "Once the code was on screen, the person may have copied it by hand.")
        
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        leave(for: 120)
        #expect(viewModel.state.step == .returned)
    }
    
    @Test
    func aSecondCopyThatFailsLocksTheAppsAgain() async throws {
        let viewModel = try await makeViewModelCopied()
        pasteboard.copyExpirationDateReturnValue = false
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 1)
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther, "The first copy worked.")
    }
    
    // MARK: - Opening an app
    
    @Test
    func anAppBeforeTheCopyOpensNothing() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(!viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled, "Copying never opens an app.")
    }
    
    @Test(arguments: [true, false])
    func appsAreIgnoredForOneSecondAfterACopy(isCopied: Bool) async throws {
        pasteboard.copyExpirationDateReturnValue = isCopied
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        
        for wait in [0, 0.5, 0.4] {
            clock.advance(by: wait)
            viewModel.context.send(viewAction: .openApp(otherBank))
            await settle()
            #expect(!opener.openUniversalLinksOnlyCalled)
            #expect(!viewModel.state.isCopyFirstShown)
        }
        
        clock.advance(by: 0.2)
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned || viewModel.state.isCopyFirstShown }
        #expect(opener.openUniversalLinksOnlyCalled == isCopied)
    }
    
    @Test
    func aSecondCopyStartsTheSecondAgain() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 5)
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(!opener.openUniversalLinksOnlyCalled)
    }
    
    @Test
    func anOpenedAppLeadsToTheQuestion() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://other.example.org/open/")
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.universalLinksOnly == true)
        #expect(serviceCards.lastUsedAppID(for: message) == "app2")
        #expect(makeViewModel().state.lastUsedAppID == "app2")
        
        viewModel.context.send(viewAction: .notPaid)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.copyState == .copied)
        #expect(viewModel.state.code != nil)
    }
    
    @Test
    func theStorePageKeepsTheCopiedCode() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(demoBank))
        try await eventually { viewModel.state.lastUsedAppID == "app4" }
        
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://apps.apple.com/app/id123456783")
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.universalLinksOnly == false)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.copyState == .copied)
    }
    
    @Test
    func anAppThatDoesNotOpenOffersItsStorePage() async throws {
        opener.openUniversalLinksOnlyReturnValue = false
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.failedLaunch != nil }
        #expect(viewModel.state.failedLaunch?.app == otherBank)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.lastUsedAppID == nil)
        #expect(opener.openUniversalLinksOnlyCallsCount == 1, "The store only opens on its own tap.")
        
        opener.openUniversalLinksOnlyReturnValue = true
        viewModel.context.send(viewAction: .openStoreAfterFailure)
        try await eventually { viewModel.state.lastUsedAppID == "app2" }
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://apps.apple.com/app/id123456781")
        #expect(viewModel.state.step == .pay)
    }
    
    @Test
    func theChoiceBetweenTwoAppsIsAskedOnce() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(exampleBank))
        #expect(viewModel.context.appToChoose == exampleBank)
        await settle()
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        viewModel.context.send(viewAction: .chooseTarget(exampleBank.targets[1], exampleBank))
        #expect(viewModel.context.appToChoose == nil)
        try await eventually { opener.openUniversalLinksOnlyCallsCount == 1 }
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://apps.apple.com/app/id123456780")
        await settle()
        
        viewModel.context.send(viewAction: .openApp(exampleBank))
        #expect(viewModel.context.appToChoose == nil)
        try await eventually { opener.openUniversalLinksOnlyCallsCount == 2 }
        await settle()
        
        viewModel.context.send(viewAction: .switchTarget(exampleBank))
        #expect(viewModel.context.appToChoose == exampleBank)
        #expect(makeViewModel().state.chosenTarget(of: exampleBank) == exampleBank.targets[1])
    }
    
    @Test(arguments: [true, false])
    func aLateLaunchSaysNothingAboutAnotherPayment(isOpened: Bool) async throws {
        let launches = Pending<Bool>()
        opener.openUniversalLinksOnlyClosure = { _, _ in await launches.wait() }
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { launches.count == 1 }
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        launches.answerAll(isOpened)
        await settle()
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.failedLaunch == nil)
        #expect(viewModel.state.copyState == .notCopied)
    }
    
    // MARK: - Leaving and coming back
    
    @Test(arguments: [(60.0, ServicePaymentScreenViewState.Step.pay), (61, .returned), (900, .expired)])
    func comingBack(after seconds: TimeInterval, step: ServicePaymentScreenViewState.Step) async throws {
        let viewModel = try await makeViewModelCopied()
        leave(for: seconds)
        #expect(viewModel.state.step == step)
        #expect((viewModel.state.code == nil) == (step == .expired))
    }
    
    @Test
    func aLongAbsenceAsksOnlyAfterTheCodeWasTaken() async throws {
        let viewModel = try await makeViewModelAtCode()
        leave(for: 120)
        #expect(viewModel.state.step == .pay)
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        leave(for: 120)
        #expect(viewModel.state.step == .returned)
    }
    
    @Test
    func anExpiredCodeIsGone() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        leave(for: 1000)
        #expect(viewModel.state.step == .expired)
        #expect(viewModel.state.code == nil)
        #expect(viewModel.state.details != nil, "The amount stays, so the person knows which code it was.")
        
        viewModel.context.send(viewAction: .notPaid)
        #expect(viewModel.state.step == .expired)
        
        viewModel.context.send(viewAction: .requestNewCode)
        #expect(viewModel.state.step == .pay)
        #expect(pasteboard.clearCallsCount == 2)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.copyState == .notCopied)
        #expect(viewModel.state.amountNotice == nil)
        #expect(api.paymentCodeRefOptionMinorServiceTokenCallsCount == 2)
    }
    
    @Test
    func theCodeLeavesTheScreenByItself() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, showFor: 0.05))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        
        try await Task.sleep(for: .milliseconds(200))
        try await eventually { viewModel.state.step == .expired }
        #expect(viewModel.state.code == nil)
    }
    
    @Test
    func aReceiptIsSentFromTheRoom() {
        let viewModel = makeViewModel()
        viewModel.context.send(viewAction: .sendReceipt(.photoLibrary))
        viewModel.context.send(viewAction: .close)
        #expect(actions.received == [.sendReceipt(.photoLibrary), .dismiss])
    }
    
    @Test
    func closingDropsTheCode() async throws {
        let viewModel = try await makeViewModelCopied()
        await settle()
        let reads = api.cardRefServiceTokenCallsCount
        
        viewModel.stop()
        viewModel.stop()
        #expect(viewModel.state.code == nil)
        #expect(pasteboard.clearCallsCount == 1, "The person may be on the way to pay.")
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == reads + 1, "The card is read again.")
        
        leave(for: 1000)
        #expect(viewModel.state.step == .pay)
    }
    
    @Test
    func theCodeIsNeverPrinted() async throws {
        let viewModel = try await makeViewModelCopied()
        #expect(!"\(viewModel.state)".contains("EXAMPLE-0000"))
    }
    
    // MARK: - Private
    
    private final class Clock {
        private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)
        
        func read() -> Date {
            now
        }
        
        func advance(by seconds: TimeInterval) {
            now += seconds
        }
    }
    
    private final class Actions {
        var received: [ServicePaymentScreenViewModelAction] = []
        var cancellables: Set<AnyCancellable> = []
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
    
    private var exampleBank: ServicePaymentApp {
        ServicePaymentSheet.mock.apps[0]
    }
    
    private var otherBank: ServicePaymentApp {
        ServicePaymentSheet.mock.apps[1]
    }
    
    private var demoBank: ServicePaymentApp {
        ServicePaymentSheet.mock.apps[3]
    }
    
    private func makeViewModel() -> ServicePaymentScreenViewModel {
        let viewModel = ServicePaymentScreenViewModel(message: message,
                                                      serviceCards: serviceCards,
                                                      appLauncher: ServicePaymentAppLauncher(opener: opener),
                                                      canSendReceipt: true,
                                                      pasteboard: pasteboard,
                                                      notificationCenter: notificationCenter,
                                                      now: clock.read)
        viewModel.actionsPublisher
            .sink { [actions] in actions.received.append($0) }
            .store(in: &actions.cancellables)
        return viewModel
    }
    
    private func makeViewModelAtChoice() async throws -> ServicePaymentScreenViewModel {
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .choose }
        return viewModel
    }
    
    /// Its request clears the pasteboard once, for a code of an earlier sheet.
    private func makeViewModelAtCode() async throws -> ServicePaymentScreenViewModel {
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        return viewModel
    }
    
    /// With the pause after the copy already over.
    private func makeViewModelCopied() async throws -> ServicePaymentScreenViewModel {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 1)
        return viewModel
    }
    
    /// Leaves the view model at the choice. Later requests get their code again.
    private func meetConflict(_ viewModel: ServicePaymentScreenViewModel, payment: ServicePayment = .mock()) async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in .success(.changed(message: "The price changed", payment: payment)) }
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.step == .choose }
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor))) }
    }
    
    /// After going back, after another choice and after the sheet closed.
    private func expectNoEffect(ofLate answer: Result<ServicePaymentCodeAnswer, ServiceCardsError>, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually({ codes.count == 1 }, sourceLocation: sourceLocation)
        viewModel.context.send(viewAction: .back)
        codes.answerAll(answer)
        await settle()
        #expect(viewModel.state.step == .choose, sourceLocation: sourceLocation)
        #expect(viewModel.state.payment == .mock(), sourceLocation: sourceLocation)
        #expect(viewModel.state.changeMessage == nil, sourceLocation: sourceLocation)
        #expect(viewModel.state.code == nil, sourceLocation: sourceLocation)
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually({ codes.count == 1 }, sourceLocation: sourceLocation)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        codes.answerAll(answer)
        try await eventually({ codes.count == 1 }, sourceLocation: sourceLocation)
        #expect(viewModel.state.step == .pay, sourceLocation: sourceLocation)
        #expect(viewModel.state.selectedOption == .mockAllTickets, sourceLocation: sourceLocation)
        #expect(viewModel.state.payment == .mock(), sourceLocation: sourceLocation)
        #expect(viewModel.state.code == nil, sourceLocation: sourceLocation)
        
        viewModel.stop()
        codes.answerAll(answer)
        await settle()
        #expect(viewModel.state.step == .pay, sourceLocation: sourceLocation)
        #expect(viewModel.state.payment == .mock(), sourceLocation: sourceLocation)
        #expect(viewModel.state.code == nil, sourceLocation: sourceLocation)
        #expect(actions.received.isEmpty, sourceLocation: sourceLocation)
    }
    
    private func leave(for seconds: TimeInterval) {
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        clock.advance(by: seconds)
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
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
