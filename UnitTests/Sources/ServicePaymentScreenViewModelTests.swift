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
    
    @Test
    func opensWithThePaymentOptions() async throws {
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
    func sheetIsAvailableWhileThePaymentIsLoading() async throws {
        let payments = Pending<Result<ServicePayment, ServiceCardsError>>()
        api.paymentRefServiceTokenClosure = { _, _, _ in await payments.wait() }
        let viewModel = makeViewModel()
        
        try await eventually { viewModel.state.sheet != nil && payments.count == 1 }
        #expect(viewModel.state.step == .loading)
        
        payments.answerAll(.success(.mock()))
        try await eventually { viewModel.state.step == .choose }
    }
    
    @Test
    func failedPaymentRequestCanBeRetried() async throws {
        api.paymentRefServiceTokenReturnValue = .failure(.unavailable)
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .unavailable }
        #expect(viewModel.state.sheet != nil)
        
        api.paymentRefServiceTokenReturnValue = .success(.mock())
        viewModel.context.send(viewAction: .retry)
        #expect(viewModel.state.step == .loading)
        try await eventually { viewModel.state.step == .choose }
        #expect(api.paymentSheetServiceTokenCallsCount == 1, "A retry must reuse the loaded sheet.")
        #expect(actions.received.isEmpty)
    }
    
    @Test
    func failedSheetRequestCanBeRetried() async throws {
        api.paymentSheetServiceTokenReturnValue = .failure(.unavailable)
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .unavailable }
        #expect(viewModel.state.sheet == nil)
        
        api.paymentSheetServiceTokenReturnValue = .success(.mock)
        viewModel.context.send(viewAction: .retry)
        try await eventually { viewModel.state.step == .choose }
    }
    
    @Test(arguments: [ServiceCardsError.invalidAnswer, .notFound, .rejected(status: 403)])
    func unusableSheetOpensThePortal(error: ServiceCardsError) async throws {
        api.paymentSheetServiceTokenReturnValue = .failure(error)
        let viewModel = makeViewModel()
        try await eventually { !actions.received.isEmpty }
        #expect(actions.received == [.openPortal(.payment)])
        #expect(viewModel.state.step == .loading)
    }
    
    @Test(arguments: [ServiceCardsError.notConnected, .notFound])
    func dismissesWhenTheConnectionOrCardIsMissing(error: ServiceCardsError) async throws {
        api.paymentRefServiceTokenReturnValue = .failure(error)
        let viewModel = makeViewModel()
        try await eventually { !actions.received.isEmpty }
        #expect(actions.received == [.dismiss])
        #expect(viewModel.state.payment == nil)
    }
    
    @Test(arguments: [ServicePayment.State.paid, .review])
    func showsSettledPayment(state: ServicePayment.State) async throws {
        api.paymentRefServiceTokenReturnValue = .success(.mock(state: state, message: "Nothing to pay"))
        let viewModel = makeViewModel()
        try await eventually { viewModel.state.step == .settled }
        
        viewModel.context.send(viewAction: .openPortal)
        #expect(actions.received == [.openPortal(.details)])
    }
    
    @Test
    func closingDiscardsThePendingResponse() async throws {
        let sheets = Pending<Result<ServicePaymentSheet, ServiceCardsError>>()
        api.paymentSheetServiceTokenClosure = { _, _ in await sheets.wait() }
        let viewModel = makeViewModel()
        try await eventually { sheets.count == 1 }
        
        viewModel.context.send(viewAction: .close)
        sheets.answerAll(.failure(.notFound))
        await settle()
        #expect(actions.received == [.dismiss], "The portal must not open after the sheet is closed.")
    }
    
    @Test
    func fixedAmountRequestsTheCodeImmediately() async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        #expect(viewModel.state.step == .pay)
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.details == nil)
        #expect(viewModel.state.canGoBack)
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.option == "child")
        #expect(api.paymentCodeRefOptionMinorServiceTokenReceivedArguments?.minor == 168_000)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(!pasteboard.copyExpirationDateCalled, "Copying requires an issued code.")
        
        codes.answerAll(.success(.code(.mock())))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details == .init(.mock()))
        #expect(viewModel.state.copyState == .notCopied)
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test(arguments: [("", Int64?.none, false), ("0", nil, false), ("1.000,00", 100_000, false), ("1000", 100_000, false), ("1680.00", 168_000, false),
                      ("1680,01", nil, true), ("4.000", nil, true), ("1.0000", nil, false), ("abc", nil, false)])
    func validatesCustomAmounts(text: String, minor: Int64?, isTooHigh: Bool) async throws {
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
    func balanceIsUpdatedWithEachCode() async throws {
        let viewModel = try await makeViewModelAtChoice()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, open: minor < 168_000 ? 168_000 : nil))) }
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details?.balance == .init(open: 168_000, after: 68000))
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        #expect(viewModel.state.details?.balance == .init(open: 168_000, after: 68000))
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .back)
        viewModel.context.amount = "1.680,00"
        viewModel.context.send(viewAction: .confirmAmount)
        #expect(viewModel.state.details == nil)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details == .init(.mock()), "A payment of the full amount leaves no balance to display.")
    }
    
    @Test(arguments: [true, false])
    func reservesBalanceRowsForAPartialAmount(answerHasBalance: Bool) async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.details == nil)
        #expect(viewModel.state.balanceRows == .init(balance: nil, widestMinor: 168_000), "The balance rows must be reserved to avoid a layout shift.")
        
        codes.answerAll(.success(.code(.mock(minor: 100_000, open: answerHasBalance ? 168_000 : nil))))
        try await eventually { viewModel.state.code != nil }
        let expectedRows = answerHasBalance ? ServicePaymentScreenViewState.BalanceRows(balance: .init(open: 168_000, after: 68000), widestMinor: 168_000) : nil
        #expect(viewModel.state.balanceRows == expectedRows)
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        #expect(viewModel.state.balanceRows == expectedRows)
    }
    
    // Test arguments cannot use the mock options, which are isolated to the main actor.
    @Test(arguments: [(false, "", false), (true, "1.680,00", false), (true, "1.679,99", true)])
    func showsBalancePlaceholderOnlyForCustomAmountsBelowTheMaximum(typed: Bool, text: String, isWaiting: Bool) async throws {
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
    func hidesTheBalanceOnceTheUserMayHavePaid() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, open: 168_000))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.000,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        let balanceRows = ServicePaymentScreenViewState.BalanceRows(balance: .init(open: 168_000, after: 68000), widestMinor: 168_000)
        #expect(viewModel.state.balanceRows == balanceRows)
        
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 1)
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        #expect(viewModel.state.details?.balance != nil)
        #expect(viewModel.state.balanceRows == nil, "The balance is unknown once the user may have paid.")
        
        viewModel.context.send(viewAction: .notPaid)
        #expect(viewModel.state.balanceRows == balanceRows)
        
        leave(for: 1000)
        #expect(viewModel.state.step == .expired)
        #expect(viewModel.state.details?.balance != nil)
        #expect(viewModel.state.balanceRows == nil)
    }
    
    @Test
    func backReturnsToThePreviousStep() async throws {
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
    func payFirstCardReplacesTheCurrentCard() async throws {
        let payFirst = ServicePayment.CardToPayFirst(ref: "drawing", text: "Drawing class fills up first", action: "Pay for Drawing class")
        api.paymentRefServiceTokenClosure = { ref, _, _ in .success(.mock(payFirst: ref == "pottery" ? payFirst : nil)) }
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .payFirstCard)
        #expect(viewModel.state.step == .pay, "The action is only available on the option list.")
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
    func ignoresResponseForAnAbandonedOption() async throws {
        let codes = Pending<Result<ServicePaymentCodeAnswer, ServiceCardsError>>()
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in await codes.wait() }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { codes.count == 1 }
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        await settle()
        #expect(api.paymentCodeRefOptionMinorServiceTokenCallsCount == 1, "The next request must wait for the previous one.")
        
        codes.answerAll(.success(.code(.mock())))
        try await eventually { codes.count == 1 }
        #expect(viewModel.state.code == nil)
        #expect(viewModel.state.step == .pay)
        
        codes.answerAll(.success(.code(.mock(minor: 600_000))))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.details?.minor == 600_000)
    }
    
    @Test
    func lateCodeForAnAbandonedOptionIsIgnored() async throws {
        try await expectNoEffect(ofLate: .success(.code(.mock())))
    }
    
    @Test
    func lateConflictForAnAbandonedOptionIsIgnored() async throws {
        try await expectNoEffect(ofLate: .success(.changed(message: "The price changed", payment: .mock(options: [.mockAllTickets]))))
    }
    
    @Test
    func lateFailureForAnAbandonedOptionIsIgnored() async throws {
        try await expectNoEffect(ofLate: .failure(.unavailable))
    }
    
    // `invalidAnswer` includes a code for an amount other than the requested one.
    @Test(arguments: [ServiceCardsError.unavailable, .invalidAnswer])
    func failedCodeRequestCanBeRetried(error: ServiceCardsError) async throws {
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
    
    @Test
    func conflictAfterCopyShowsNoticeUntilTheNewCodeIsCopied() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        
        let newOption = ServicePayment.Option(id: "child", label: "Child tickets", detail: "Before: R$ 1.680,00", note: nil, amount: .fixed(68000))
        try await meetConflict(viewModel, payment: .mock(options: [newOption]))
        #expect(viewModel.state.changeMessage == "The price changed")
        #expect(viewModel.state.payment?.options == [newOption])
        #expect(viewModel.state.selectedOption == nil)
        #expect(viewModel.state.code == nil)
        
        viewModel.context.send(viewAction: .select(newOption))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.copyState == .notCopied)
        #expect(viewModel.state.amountNotice == .changed(earlierMinor: 168_000))
        #expect(viewModel.state.amountNoticeText?.contains("1.680,00") == true)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.amountNotice == nil, "Copying the new code must clear the notice.")
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther, "The conflict applies only to the previously copied code.")
    }
    
    @Test
    func conflictShowsNoticeOnlyForADifferentAmount() async throws {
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
        #expect(viewModel.state.amountNotice == .changed(earlierMinor: 168_000))
    }
    
    @Test
    func conflictWithoutCopyShowsNoNotice() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .back)
        try await meetConflict(viewModel)
        
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test
    func conflictWithAPaidPaymentShowsTheSettledStep() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in .success(.changed(message: "It is paid", payment: .mock(state: .paid))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.step == .settled }
    }
    
    @Test
    func selectingAnotherAmountAfterCopyShowsNotice() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        #expect(viewModel.state.amountNotice == nil, "The notice must not appear before the new code is issued.")
        
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == .selectedOther)
        #expect(viewModel.state.amountNoticeText == "You chose another amount. Copy the new code before you open the bank.")
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test
    func missingSelectedOtherStringHidesTheNotice() async throws {
        api.paymentSheetServiceTokenReturnValue = try .success(ServicePaymentSheet(ServiceCardObject(ServicePaymentFixtures.sheet, field: "answer")))
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNoticeText == nil)
    }
    
    @Test
    func selectingTheSameAmountShowsNoNotice() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
        
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockTyped))
        viewModel.context.amount = "1.680,00"
        viewModel.context.send(viewAction: .confirmAmount)
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil, "An option with the same amount must not trigger the notice.")
    }
    
    @Test
    func showingTheQRCodeIsNotTreatedAsACopy() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .payWithOtherDevice)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .back)
        viewModel.context.send(viewAction: .select(.mockAllTickets))
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.amountNotice == nil)
    }
    
    @Test(arguments: [true, false])
    func failedCopyIsTreatedAsACopyOnlyIfTheCodeIsRevealed(isCodeShown: Bool) async throws {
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
        #expect(viewModel.state.amountNotice == notice, "A failed copy of the new code must not change the notice.")
    }
    
    @Test
    func failedCopyIsTreatedAsACopyIfTheCodeWasRevealedEarlier() async throws {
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
    func everyCodeRequestClearsTheCopiedCode() async throws {
        let viewModel = try await makeViewModelCopied()
        #expect(viewModel.state.copyState == .copied)
        
        viewModel.context.send(viewAction: .back)
        #expect(pasteboard.clearCallsCount == 1, "Going back must not clear the pasteboard.")
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        #expect(pasteboard.clearCallsCount == 2, "Selecting the same option must also clear the pasteboard.")
        #expect(viewModel.state.copyState == .notCopied)
        
        try await eventually { viewModel.state.code != nil }
        #expect(viewModel.state.copyState == .notCopied)
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
    }
    
    @Test
    func requestingACodeClearsACodeFromAnEarlierSheet() async throws {
        let earlierViewModel = try await makeViewModelAtCode()
        earlierViewModel.context.send(viewAction: .copyCode)
        earlierViewModel.stop()
        let clears = pasteboard.clearCallsCount
        
        let viewModel = try await makeViewModelAtChoice()
        #expect(pasteboard.clearCallsCount == clears, "Opening the sheet must not clear the pasteboard.")
        viewModel.context.send(viewAction: .select(.mockTyped))
        #expect(pasteboard.clearCallsCount == clears)
        viewModel.context.amount = "10"
        viewModel.context.send(viewAction: .confirmAmount)
        #expect(pasteboard.clearCallsCount == clears + 1)
    }
    
    @Test
    func copyExpiresWithTheCode() async throws {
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
    func failedCopyAllowsManualCopyButPreventsOpeningApps() async throws {
        pasteboard.copyExpirationDateReturnValue = false
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        #expect(viewModel.state.copyState == .failed)
        #expect(!viewModel.state.hasCodeToPaste)
        clock.advance(by: 2)
        
        viewModel.context.send(viewAction: .toggleCode)
        viewModel.context.send(viewAction: .toggleCode)
        #expect(!viewModel.state.isCodeShown)
        #expect(viewModel.state.hasCodeToPaste, "A revealed code may have been copied manually.")
        
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        leave(for: 120)
        #expect(viewModel.state.step == .returned)
    }
    
    @Test
    func failedSecondCopyPreventsOpeningApps() async throws {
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
        #expect(viewModel.state.amountNotice == .selectedOther, "The amount of the first copy must be retained.")
    }
    
    @Test
    func appsDoNotOpenBeforeTheCodeIsCopied() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled)
        
        viewModel.context.send(viewAction: .copyCode)
        #expect(!viewModel.state.isCopyFirstShown)
        #expect(!opener.openUniversalLinksOnlyCalled, "Copying must not open an app.")
    }
    
    @Test(arguments: [true, false])
    func ignoresAppTapsForOneSecondAfterACopy(isCopied: Bool) async throws {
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
    func secondCopyRestartsTheDelay() async throws {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 5)
        viewModel.context.send(viewAction: .copyCode)
        viewModel.context.send(viewAction: .openApp(otherBank))
        await settle()
        #expect(!opener.openUniversalLinksOnlyCalled)
    }
    
    @Test
    func openingAnAppShowsTheReturnStep() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://other.example.org/open/")
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.universalLinksOnly == true)
        #expect(serviceCards.lastUsedAppID(for: message) == "app1")
        #expect(makeViewModel().state.lastUsedAppID == "app1")
        
        viewModel.context.send(viewAction: .notPaid)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.copyState == .copied)
        #expect(viewModel.state.code != nil)
    }
    
    @Test
    func openingTheStorePageKeepsTheCopiedCode() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(demoBank))
        try await eventually { viewModel.state.lastUsedAppID == "app2" }
        
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://apps.apple.com/app/id123456783")
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.universalLinksOnly == false)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.copyState == .copied)
    }
    
    @Test
    func failedLaunchOffersTheStorePage() async throws {
        opener.openUniversalLinksOnlyReturnValue = false
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.failedLaunch != nil }
        #expect(viewModel.state.failedLaunch?.app == otherBank)
        #expect(viewModel.state.step == .pay)
        #expect(viewModel.state.lastUsedAppID == nil)
        #expect(opener.openUniversalLinksOnlyCallsCount == 1, "The store page must not open automatically.")
        
        opener.openUniversalLinksOnlyReturnValue = true
        viewModel.context.send(viewAction: .openStoreAfterFailure)
        try await eventually { viewModel.state.lastUsedAppID == "app1" }
        #expect(opener.openUniversalLinksOnlyReceivedArguments?.url == "https://apps.apple.com/app/id123456781")
        #expect(viewModel.state.step == .pay)
    }
    
    @Test
    func targetSelectionIsRetained() async throws {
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
    func lateLaunchResultDoesNotAffectAnotherPayment(isOpened: Bool) async throws {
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
    
    @Test(arguments: [(60.0, ServicePaymentScreenViewState.Step.pay), (61, .returned), (900, .expired)])
    func returningToForegroundUpdatesTheStep(after seconds: TimeInterval, step: ServicePaymentScreenViewState.Step) async throws {
        let viewModel = try await makeViewModelCopied()
        leave(for: seconds)
        #expect(viewModel.state.step == step)
        #expect((viewModel.state.code == nil) == (step == .expired))
    }
    
    @Test
    func longAbsenceShowsTheReturnStepOnlyIfTheUserMayHavePaid() async throws {
        let viewModel = try await makeViewModelAtCode()
        leave(for: 120)
        #expect(viewModel.state.step == .pay)
        
        viewModel.context.send(viewAction: .payWithOtherDevice)
        leave(for: 120)
        #expect(viewModel.state.step == .returned)
    }
    
    @Test
    func expiredCodeIsRemoved() async throws {
        let viewModel = try await makeViewModelCopied()
        viewModel.context.send(viewAction: .openApp(otherBank))
        try await eventually { viewModel.state.step == .returned }
        leave(for: 1000)
        #expect(viewModel.state.step == .expired)
        #expect(viewModel.state.code == nil)
        #expect(viewModel.state.details != nil, "The expired step must retain the payment details.")
        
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
    func codeExpiresAutomatically() async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor, showFor: 0.05))) }
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        
        try await Task.sleep(for: .milliseconds(200))
        try await eventually { viewModel.state.step == .expired }
        #expect(viewModel.state.code == nil)
    }
    
    @Test
    func sendReceiptForwardsTheAttachmentType() {
        let viewModel = makeViewModel()
        viewModel.context.send(viewAction: .sendReceipt(.photoLibrary))
        viewModel.context.send(viewAction: .close)
        #expect(actions.received == [.sendReceipt(.photoLibrary), .dismiss])
    }
    
    @Test
    func stoppingRemovesTheCodeAndRefreshesTheCard() async throws {
        let viewModel = try await makeViewModelCopied()
        await settle()
        let reads = api.cardRefServiceTokenCallsCount
        
        viewModel.stop()
        viewModel.stop()
        #expect(viewModel.state.code == nil)
        #expect(pasteboard.clearCallsCount == 1, "The copied code must remain in the pasteboard for the payment app.")
        await settle()
        #expect(api.cardRefServiceTokenCallsCount == reads + 1, "Closing the sheet must refresh the card.")
        
        leave(for: 1000)
        #expect(viewModel.state.step == .pay)
    }
    
    @Test
    func stateDescriptionRedactsTheCode() async throws {
        let viewModel = try await makeViewModelCopied()
        #expect(!"\(viewModel.state)".contains("EXAMPLE-0000"))
    }
    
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
        ServicePaymentSheet.mock.apps[2]
    }
    
    private var otherBank: ServicePaymentApp {
        ServicePaymentSheet.mock.apps[0]
    }
    
    private var demoBank: ServicePaymentApp {
        ServicePaymentSheet.mock.apps[1]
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
    
    /// The code request clears the pasteboard once to remove a code from an earlier sheet.
    private func makeViewModelAtCode() async throws -> ServicePaymentScreenViewModel {
        let viewModel = try await makeViewModelAtChoice()
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.code != nil }
        return viewModel
    }
    
    /// Advances the clock past the delay after a copy.
    private func makeViewModelCopied() async throws -> ServicePaymentScreenViewModel {
        let viewModel = try await makeViewModelAtCode()
        viewModel.context.send(viewAction: .copyCode)
        clock.advance(by: 1)
        return viewModel
    }
    
    private func meetConflict(_ viewModel: ServicePaymentScreenViewModel, payment: ServicePayment = .mock()) async throws {
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, _, _, _ in .success(.changed(message: "The price changed", payment: payment)) }
        viewModel.context.send(viewAction: .select(.mockChildTickets))
        try await eventually { viewModel.state.step == .choose }
        api.paymentCodeRefOptionMinorServiceTokenClosure = { _, _, minor, _, _ in .success(.code(.mock(minor: minor))) }
    }
    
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
