//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import UIKit

typealias ServicePaymentScreenViewModelType = StateStoreViewModelV2<ServicePaymentScreenViewState, ServicePaymentScreenViewAction>

/// Do not report a payment as completed. The app can only detect that a code was copied and an app was opened.
final class ServicePaymentScreenViewModel: ServicePaymentScreenViewModelType {
    /// Prevents a double tap on the copy button from opening an app.
    private static let copyPause: TimeInterval = 1
    private static let longAbsence: TimeInterval = 60
    
    private struct CopiedAmount {
        let minor: Int64
        var isOutdated = false
        
        func notice(for newMinor: Int64) -> ServicePaymentScreenViewState.AmountNotice? {
            guard newMinor != minor else { return nil }
            return isOutdated ? .changed(earlierMinor: minor) : .selectedOther
        }
    }
    
    private let openedMessage: ServiceCardMessage
    /// Differs from `openedMessage` after `payFirstCard()`.
    private var message: ServiceCardMessage
    private let serviceCards: ServiceCards
    private let appLauncher: ServicePaymentAppLauncher
    private let pasteboard: ServicePaymentPasteboardProtocol
    private let now: () -> Date
    
    private var requestTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var codeExpiresAt: Date?
    /// Also set after a failed copy if the code has been shown as text, because the user may have copied it manually.
    private var lastCopy: CopiedAmount?
    private var copiedAt: Date?
    private var leftAt: Date?
    private var isOpeningApp = false
    private var isStopped = false
    
    private let actionsSubject: PassthroughSubject<ServicePaymentScreenViewModelAction, Never> = .init()
    var actionsPublisher: AnyPublisher<ServicePaymentScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(message: ServiceCardMessage,
         serviceCards: ServiceCards,
         appLauncher: ServicePaymentAppLauncher,
         canSendReceipt: Bool,
         pasteboard: ServicePaymentPasteboardProtocol = ServicePaymentPasteboard(),
         notificationCenter: NotificationCenter = .default,
         now: @escaping () -> Date = Date.init) {
        openedMessage = message
        self.message = message
        self.serviceCards = serviceCards
        self.appLauncher = appLauncher
        self.pasteboard = pasteboard
        self.now = now
        
        super.init(initialViewState: ServicePaymentScreenViewState(cardTitle: serviceCards.presentation(of: message).content.title,
                                                                   canSendReceipt: canSendReceipt,
                                                                   locale: message.locale,
                                                                   lastUsedAppID: serviceCards.lastUsedAppID(for: message),
                                                                   chosenTargetIDs: serviceCards.chosenTargetIDs(for: message)))
        
        notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.leftAt = self?.now() }
            .store(in: &cancellables)
        notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.returnedToForeground() }
            .store(in: &cancellables)
        
        load()
    }
    
    override func process(viewAction: ServicePaymentScreenViewAction) {
        switch viewAction {
        case .select(let option):
            select(option)
        case .payFirstCard:
            payFirstCard()
        case .confirmAmount:
            guard state.step == .amount else { return }
            requestCode()
        case .copyCode:
            copyCode()
        case .toggleCode:
            toggleCode()
        case .openApp(let app):
            openApp(app)
        case .chooseTarget(let target, let app):
            state.bindings.appToChoose = nil
            state.chosenTargetIDs[app.id] = target.id
            serviceCards.setChosenTargetID(target.id, appID: app.id, for: message)
            open(target, of: app)
        case .switchTarget(let app):
            guard canOpenApps() else { return }
            state.bindings.appToChoose = app
        case .openStoreAfterFailure:
            openStoreAfterFailure()
        case .payWithOtherDevice:
            guard state.step == .pay, state.code != nil else { return }
            state.isCodeShown = false
            state.step = .qrCode
        case .notPaid:
            guard state.step == .returned else { return }
            state.step = .pay
        case .requestNewCode:
            guard state.step == .expired else { return }
            requestCode()
        case .sendReceipt(let attachment):
            actionsSubject.send(.sendReceipt(attachment))
        case .openPortal:
            actionsSubject.send(.openPortal(.details))
        case .retry:
            retry()
        case .back:
            goBack()
        case .close:
            // A late response could open the portal after the sheet closes.
            requestTask?.cancel()
            actionsSubject.send(.dismiss)
        }
    }
    
    /// Call after the sheet is dismissed. Keeps the copied code in the pasteboard for the payment app.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        cancellables.removeAll()
        requestTask?.cancel()
        dropCode()
        serviceCards.paymentSheetClosed(for: openedMessage)
        if message != openedMessage {
            serviceCards.paymentSheetClosed(for: message)
        }
    }
    
    private func load() {
        state.step = .loading
        state.changeMessage = nil
        
        startRequest { [weak self, serviceCards, message] in
            async let payment = serviceCards.payment(for: message)
            if self?.state.sheet == nil {
                let sheet = await serviceCards.paymentSheet(for: message)
                guard !Task.isCancelled, self?.received(sheet) == true else { return }
            }
            let result = await payment
            guard !Task.isCancelled else { return }
            self?.received(result)
        }
    }
    
    private func payFirstCard() {
        guard state.step == .choose, let payFirst = state.payment?.payFirst else { return }
        message = message.with(ref: payFirst.ref)
        state.cardTitle = nil
        state.payment = nil
        load()
    }
    
    private func retry() {
        guard state.step == .unavailable else { return }
        if state.selectedMinor == nil {
            load()
        } else {
            requestCode()
        }
    }
    
    /// Waits for the previous request to finish because `ServiceCards` rejects concurrent payment requests for a card.
    private func startRequest(_ request: @escaping () async -> Void) {
        let previousTask = requestTask
        previousTask?.cancel()
        requestTask = Task {
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await request()
        }
    }
    
    private func received(_ result: Result<ServicePaymentSheet, ServiceCardsError>) -> Bool {
        switch result {
        case .success(let sheet):
            state.sheet = sheet
            return true
        case .failure(.notFound), .failure(.rejected), .failure(.invalidAnswer):
            // These errors are not expected to be transient.
            actionsSubject.send(.openPortal(.payment))
        case .failure(let error):
            failed(error)
        }
        return false
    }
    
    private func received(_ result: Result<ServicePayment, ServiceCardsError>) {
        switch result {
        case .success(let payment):
            show(payment)
        case .failure(let error):
            failed(error)
        }
    }
    
    private func received(_ result: Result<ServicePaymentCodeAnswer, ServiceCardsError>) {
        switch result {
        case .success(.code(let code)):
            show(code)
        case .success(.changed(let message, let payment)):
            lastCopy?.isOutdated = true
            state.selectedOption = nil
            show(payment)
            state.changeMessage = message
        case .failure(let error):
            failed(error)
        }
    }
    
    private func failed(_ error: ServiceCardsError) {
        switch error {
        case .notConnected, .notFound:
            // The timeline card shows the error and the next step.
            actionsSubject.send(.dismiss)
        case .rateLimited, .rejected, .unavailable, .invalidAnswer, .cancelled:
            state.step = .unavailable
        }
    }
    
    private func show(_ payment: ServicePayment) {
        state.payment = payment
        state.readAt = now()
        state.step = payment.state == .open ? .choose : .settled
    }
    
    private func select(_ option: ServicePayment.Option) {
        guard state.step == .choose else { return }
        state.selectedOption = option
        state.bindings.amount = ""
        switch option.amount {
        case .fixed:
            requestCode()
        case .typed:
            state.step = .amount
        }
    }
    
    private func requestCode() {
        guard let optionID = state.selectedOption?.id, let minor = state.selectedMinor else { return }
        
        dropCode()
        pasteboard.clear()
        state.details = nil
        state.step = .pay
        
        startRequest { [weak self, serviceCards, message] in
            let result = await serviceCards.paymentCode(for: message, option: optionID, minor: minor)
            guard !Task.isCancelled else { return }
            self?.received(result)
        }
    }
    
    private func show(_ code: ServicePaymentCode) {
        state.details = .init(code)
        state.code = code.code
        state.amountNotice = lastCopy?.notice(for: code.minor)
        
        codeExpiresAt = now().addingTimeInterval(code.showFor)
        expiryTask = Task { [weak self] in
            // The continuous clock also advances while the app is suspended.
            try? await Task.sleep(for: .seconds(code.showFor), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }
    
    private func copyCode() {
        guard state.step == .pay, let code = state.code, let codeExpiresAt else { return }
        copiedAt = now()
        state.isCopyFirstShown = false
        
        if pasteboard.copy(code, expirationDate: codeExpiresAt) {
            state.copyState = .copied
            state.isCodeShown = false
            state.amountNotice = nil
        } else {
            state.copyState = .failed
        }
        rememberCopy()
    }
    
    private func toggleCode() {
        guard state.code != nil else { return }
        state.isCodeShown.toggle()
        if state.isCodeShown {
            state.isCodeRevealed = true
            rememberCopy()
        }
    }
    
    private func rememberCopy() {
        guard state.hasCodeToPaste, let minor = state.details?.minor else { return }
        lastCopy = CopiedAmount(minor: minor)
    }
    
    private func expire() {
        guard state.code != nil else { return }
        dropCode()
        state.step = .expired
    }
    
    private func dropCode() {
        expiryTask?.cancel()
        expiryTask = nil
        codeExpiresAt = nil
        state.code = nil
        state.copyState = .notCopied
        state.isCodeShown = false
        state.isCodeRevealed = false
        state.amountNotice = nil
        state.isCopyFirstShown = false
        state.failedLaunch = nil
        state.bindings.appToChoose = nil
    }
    
    private func openApp(_ app: ServicePaymentApp) {
        guard canOpenApps() else { return }
        if let target = state.chosenTarget(of: app) {
            open(target, of: app)
        } else {
            state.bindings.appToChoose = app
        }
    }
    
    private func canOpenApps() -> Bool {
        guard state.step == .pay, state.code != nil, !isOpeningApp else { return false }
        if let copiedAt, (0..<Self.copyPause).contains(now().timeIntervalSince(copiedAt)) {
            return false
        }
        guard state.copyState == .copied else {
            state.isCopyFirstShown = true
            return false
        }
        return true
    }
    
    private func open(_ target: ServicePaymentTarget, of app: ServicePaymentApp) {
        guard state.step == .pay, state.copyState == .copied, let code = state.code, !isOpeningApp else { return }
        isOpeningApp = true
        state.failedLaunch = nil
        
        Task {
            let outcome = await appLauncher.open(target)
            isOpeningApp = false
            guard !isStopped else { return }
            
            // The user may have selected another payment while the app was opening.
            let isStillPaying = state.step == .pay && state.code == code
            switch outcome {
            case .openedApp:
                opened(app)
                if isStillPaying {
                    state.step = .returned
                }
            case .openedStore:
                opened(app)
            case .failed:
                if isStillPaying {
                    state.failedLaunch = .init(app: app, target: target)
                }
            }
        }
    }
    
    private func openStoreAfterFailure() {
        guard let failedLaunch = state.failedLaunch else { return }
        Task {
            if await appLauncher.openStore(of: failedLaunch.target) {
                opened(failedLaunch.app)
            }
        }
    }
    
    private func opened(_ app: ServicePaymentApp) {
        state.lastUsedAppID = app.id
        serviceCards.setLastUsedAppID(app.id, for: message)
    }
    
    private func returnedToForeground() {
        let absence = leftAt.map { now().timeIntervalSince($0) } ?? 0
        leftAt = nil
        
        if let codeExpiresAt, codeExpiresAt <= now() {
            expire()
        } else if absence > Self.longAbsence, state.canHavePaid {
            state.step = .returned
        }
    }
    
    private func goBack() {
        switch state.step {
        case .amount:
            state.selectedOption = nil
            state.step = .choose
        case .pay:
            requestTask?.cancel()
            dropCode()
            if state.typedRange == nil {
                state.selectedOption = nil
                state.step = .choose
            } else {
                state.step = .amount
            }
        case .qrCode:
            state.isCodeShown = false
            state.step = .pay
        case .loading, .unavailable, .choose, .returned, .expired, .settled:
            break
        }
    }
}
