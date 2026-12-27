//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import UIKit

typealias ServicePaymentScreenViewModelType = StateStoreViewModelV2<ServicePaymentScreenViewState, ServicePaymentScreenViewAction>

/// Never says that something was paid: it only knows what the person copied and opened here.
final class ServicePaymentScreenViewModel: ServicePaymentScreenViewModelType {
    /// The second half of a double tap on the copy button must not open an app.
    private static let copyPause: TimeInterval = 1
    /// After more than this the person had time to pay.
    private static let longAbsence: TimeInterval = 60
    
    private struct TakenPayment: Equatable {
        let ref: String?
        let optionID: String
        let minor: Int64
    }
    
    /// The card the sheet was opened from.
    private let openedMessage: ServiceCardMessage
    /// What is paid now: the card above, or another one the person went on to.
    private var message: ServiceCardMessage
    private let serviceCards: ServiceCards
    private let appLauncher: ServicePaymentAppLauncher
    private let pasteboard: ServicePaymentPasteboardProtocol
    private let now: () -> Date
    
    private var requestTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var codeExpiresAt: Date?
    /// What the last code pays that the person took from here.
    private var takenPayment: TakenPayment?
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
         pasteboard: ServicePaymentPasteboardProtocol = ServicePaymentPasteboard.shared,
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
            tookCode()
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
            // Its answer must not open a page over the room that the person returns to.
            requestTask?.cancel()
            actionsSubject.send(.dismiss)
        }
    }
    
    /// Called once the sheet is gone. The copied code stays in the pasteboard, because the person may be on the way to pay.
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
    
    // MARK: - Reading
    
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
        // Both name the payment that was left.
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
    
    /// The service takes one payment request per card at a time, so the one before has to end first.
    private func startRequest(_ request: @escaping () async -> Void) {
        let previousTask = requestTask
        previousTask?.cancel()
        requestTask = Task {
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await request()
        }
    }
    
    /// - Returns: Whether there are texts to go on with.
    private func received(_ result: Result<ServicePaymentSheet, ServiceCardsError>) -> Bool {
        switch result {
        case .success(let sheet):
            state.sheet = sheet
            return true
        case .failure(.notFound), .failure(.rejected), .failure(.invalidAnswer):
            // Asking again would give the same answer, and the service's own page still works.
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
            pasteboard.clear()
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
            // The card already shows why, and what to do.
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
    
    // MARK: - Code
    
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
        let payment = TakenPayment(ref: message.card.ref, optionID: optionID, minor: minor)
        
        dropCode()
        state.details = nil
        state.step = .pay
        // Also a code from an earlier sheet, which nothing here knows about.
        if takenPayment != payment {
            pasteboard.clear()
        }
        
        startRequest { [weak self, serviceCards, message] in
            let result = await serviceCards.paymentCode(for: message, option: optionID, minor: minor)
            guard !Task.isCancelled else { return }
            self?.received(result)
        }
    }
    
    private func show(_ code: ServicePaymentCode) {
        state.details = .init(code)
        state.code = code.code
        if let takenPayment, takenPayment.minor != code.minor {
            state.earlierMinor = takenPayment.minor
        }
        
        codeExpiresAt = now().addingTimeInterval(code.showFor)
        expiryTask = Task { [weak self] in
            // This clock also runs while the app is suspended, so the code is gone when the person is back.
            try? await Task.sleep(for: .seconds(code.showFor), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }
    
    private func copyCode() {
        guard state.step == .pay, let code = state.code, let codeExpiresAt else { return }
        copiedAt = now()
        state.isCopyFirstShown = false
        
        guard pasteboard.copy(code, expirationDate: codeExpiresAt) else {
            state.copyState = .failed
            return
        }
        state.copyState = .copied
        state.isCodeShown = false
        state.earlierMinor = nil
        tookCode()
    }
    
    private func toggleCode() {
        guard state.code != nil else { return }
        state.isCodeShown.toggle()
        if state.isCodeShown {
            state.isCodeRevealed = true
            tookCode()
        }
    }
    
    private func tookCode() {
        guard let optionID = state.selectedOption?.id, let minor = state.details?.minor else { return }
        takenPayment = TakenPayment(ref: message.card.ref, optionID: optionID, minor: minor)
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
        state.earlierMinor = nil
        state.isCopyFirstShown = false
        state.failedLaunch = nil
        state.bindings.appToChoose = nil
    }
    
    // MARK: - Apps
    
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
        guard state.hasCodeToPaste else {
            state.isCopyFirstShown = true
            return false
        }
        return true
    }
    
    private func open(_ target: ServicePaymentTarget, of app: ServicePaymentApp) {
        guard state.step == .pay, state.hasCodeToPaste, let code = state.code, !isOpeningApp else { return }
        isOpeningApp = true
        state.failedLaunch = nil
        
        Task {
            let outcome = await appLauncher.open(target)
            isOpeningApp = false
            guard !isStopped else { return }
            
            // The person may have gone back and chosen another payment meanwhile.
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
    
    // MARK: - Leaving and coming back
    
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
