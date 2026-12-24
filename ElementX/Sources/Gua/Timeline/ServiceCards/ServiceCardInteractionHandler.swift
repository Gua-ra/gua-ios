//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// Where a card's buttons lead without the payment sheet.
struct ServiceCardLinks: Hashable {
    /// The button that pays.
    let pay: URL?
    /// The first of the other buttons.
    let details: URL?
}

enum TimelineViewServiceCardAction {
    case appeared(ServiceCardMessage, sentAt: Date)
    case disappeared(ServiceCardMessage)
    case refresh(ServiceCardMessage)
    case connect(ServiceCardMessage, ServiceCardLinks)
    case pay(ServiceCardMessage, ServiceCardLinks)
    /// Also when the person closed the sheet, which no view model hears about.
    case sheetDismissed
}

/// What a card presents over the timeline.
enum ServiceCardSheet: Identifiable {
    case connect(ServiceConnectSheetViewModel)
    case payment(ServicePaymentScreenViewModel)
    
    var id: ObjectIdentifier {
        switch self {
        case .connect(let viewModel): ObjectIdentifier(viewModel)
        case .payment(let viewModel): ObjectIdentifier(viewModel)
        }
    }
}

enum ServiceCardInteractionHandlerAction {
    /// Replaces the sheet that is shown, and closes it when nil.
    case present(ServiceCardSheet?)
    case openPortal(URL)
    /// A receipt, which goes through the room's own pickers in the language of the card it pays.
    case attach(ComposerAttachmentType, language: ServiceLocale?)
}

/// Runs what a card starts: signing in at its service and the payment sheet.
final class ServiceCardInteractionHandler {
    private let serviceCards: ServiceCards
    private let appLauncher: ServicePaymentAppLauncher
    private let makeConnectPresenter: (ServiceLocale?) -> ServiceConnectPresenterProtocol
    private let canSendReceipt: () -> Bool
    
    private var sheet: ServiceCardSheet?
    private var sheetCancellable: AnyCancellable?
    /// Opened once the sheet is gone, because two sheets cannot change places at the same time.
    private var pendingAttachment: (type: ComposerAttachmentType, language: ServiceLocale?)?
    
    private let actionsSubject: PassthroughSubject<ServiceCardInteractionHandlerAction, Never> = .init()
    var actions: AnyPublisher<ServiceCardInteractionHandlerAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(serviceCards: ServiceCards,
         appLauncher: ServicePaymentAppLauncher = ServicePaymentAppLauncher(opener: ServiceURLOpener()),
         makeConnectPresenter: @escaping (ServiceLocale?) -> ServiceConnectPresenterProtocol,
         canSendReceipt: @escaping () -> Bool) {
        self.serviceCards = serviceCards
        self.appLauncher = appLauncher
        self.makeConnectPresenter = makeConnectPresenter
        self.canSendReceipt = canSendReceipt
    }
    
    func process(_ action: TimelineViewServiceCardAction) {
        switch action {
        case .appeared(let message, let sentAt):
            serviceCards.cardAppeared(message, sentAt: sentAt)
        case .disappeared(let message):
            serviceCards.cardDisappeared(message)
        case .refresh(let message):
            serviceCards.refresh(message)
        case .connect(let message, let links):
            presentConnectSheet(for: message, links: links, purpose: .seeValues)
        case .pay(let message, let links):
            pay(message, links: links)
        case .sheetDismissed:
            sheetDismissed()
        }
    }
    
    // MARK: - Private
    
    private func sheetDismissed() {
        stopPayment()
        sheet = nil
        sheetCancellable = nil
        
        if let pendingAttachment {
            self.pendingAttachment = nil
            actionsSubject.send(.attach(pendingAttachment.type, language: pendingAttachment.language))
        }
    }
    
    private func pay(_ message: ServiceCardMessage, links: ServiceCardLinks) {
        switch serviceCards.presentation(of: message).payAction {
        case .hidden:
            break
        case .connect:
            presentConnectSheet(for: message, links: links, purpose: .pay)
        case .paymentSheet:
            presentPaymentSheet(for: message, links: links)
        case .openURL:
            openPortal(links.pay)
        }
    }
    
    private func presentConnectSheet(for message: ServiceCardMessage, links: ServiceCardLinks, purpose: ServiceConnectSheetViewState.Purpose) {
        let viewModel = ServiceConnectSheetViewModel(source: message.source,
                                                     purpose: purpose,
                                                     senderDisplayName: message.senderDisplayName,
                                                     canPay: message.card.pay != nil,
                                                     locale: message.locale,
                                                     serviceCards: serviceCards,
                                                     presenter: makeConnectPresenter(message.locale))
        sheetCancellable = viewModel.actionsPublisher.sink { [weak self] action in
            guard let self else { return }
            switch action {
            case .connected:
                Task { await self.connected(to: message, links: links, purpose: purpose, sheetID: ObjectIdentifier(viewModel)) }
            case .openPortal:
                present(nil)
                openPortal(purpose == .pay ? links.pay : links.details ?? links.pay)
            case .dismiss:
                present(nil)
            }
        }
        present(.connect(viewModel))
    }
    
    /// Goes on to the payment only when the service offers it here, and the person still waits for it.
    private func connected(to message: ServiceCardMessage,
                           links: ServiceCardLinks,
                           purpose: ServiceConnectSheetViewState.Purpose,
                           sheetID: ServiceCardSheet.ID) async {
        if purpose == .pay {
            await serviceCards.waitForRefresh(of: message)
        }
        guard sheet?.id == sheetID else { return }
        
        if purpose == .pay, serviceCards.presentation(of: message).payAction == .paymentSheet {
            presentPaymentSheet(for: message, links: links)
        } else {
            present(nil)
        }
    }
    
    private func presentPaymentSheet(for message: ServiceCardMessage, links: ServiceCardLinks) {
        let viewModel = ServicePaymentScreenViewModel(message: message,
                                                      serviceCards: serviceCards,
                                                      appLauncher: appLauncher,
                                                      canSendReceipt: canSendReceipt())
        sheetCancellable = viewModel.actionsPublisher.sink { [weak self] action in
            guard let self else { return }
            switch action {
            case .openPortal(let page):
                present(nil)
                openPortal(page == .payment ? links.pay : links.details ?? links.pay)
            case .sendReceipt(let attachment):
                pendingAttachment = (attachment, message.locale)
                present(nil)
            case .dismiss:
                present(nil)
            }
        }
        present(.payment(viewModel))
    }
    
    private func stopPayment() {
        if case .payment(let viewModel) = sheet {
            viewModel.stop()
        }
    }
    
    private func present(_ sheet: ServiceCardSheet?) {
        // Kept when closing, until the sheet is gone.
        if let sheet {
            // Nobody hears about a sheet that another one replaced while it was closing.
            stopPayment()
            pendingAttachment = nil
            self.sheet = sheet
        }
        actionsSubject.send(.present(sheet))
    }
    
    private func openPortal(_ url: URL?) {
        guard let url else { return }
        actionsSubject.send(.openPortal(url))
    }
}
