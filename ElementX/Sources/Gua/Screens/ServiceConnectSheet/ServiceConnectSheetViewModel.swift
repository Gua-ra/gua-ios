//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

typealias ServiceConnectSheetViewModelType = StateStoreViewModelV2<ServiceConnectSheetViewState, ServiceConnectSheetViewAction>

final class ServiceConnectSheetViewModel: ServiceConnectSheetViewModelType {
    private let source: ServiceCardSource
    private let serviceCards: ServiceCards
    private let presenter: ServiceConnectPresenterProtocol
    
    private let actionsSubject: PassthroughSubject<ServiceConnectSheetViewModelAction, Never> = .init()
    var actionsPublisher: AnyPublisher<ServiceConnectSheetViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(source: ServiceCardSource,
         purpose: ServiceConnectSheetViewState.Purpose,
         senderDisplayName: String? = nil,
         canPay: Bool = false,
         locale: ServiceLocale? = nil,
         serviceCards: ServiceCards,
         presenter: ServiceConnectPresenterProtocol) {
        self.source = source
        self.serviceCards = serviceCards
        self.presenter = presenter
        super.init(initialViewState: ServiceConnectSheetViewState(purpose: purpose,
                                                                  host: String(source.service.trimmingPrefix("https://")),
                                                                  serviceName: Self.serviceName(senderDisplayName),
                                                                  canPay: canPay,
                                                                  locale: locale))
    }
    
    override func process(viewAction: ServiceConnectSheetViewAction) {
        switch viewAction {
        case .signIn:
            Task { await signIn() }
        case .openPortal:
            actionsSubject.send(.openPortal)
        case .cancel:
            actionsSubject.send(.dismiss)
        }
    }
    
    /// `isConnecting` remains true after a successful sign-in until the sheet is dismissed or replaced.
    private func signIn() async {
        guard !state.isConnecting else { return }
        state.isConnecting = true
        state.hasFailed = false
        
        switch await serviceCards.connect(to: source, presenter: presenter) {
        case .success:
            actionsSubject.send(.connected)
        case .failure(let error):
            state.isConnecting = false
            state.hasFailed = error != .cancelled
        }
    }
    
    /// The display name is controlled by the sender and untrusted. Returns nil for a name that is too long or violates the content rules.
    private static func serviceName(_ displayName: String?) -> String? {
        guard let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              name.unicodeScalars.count <= ServiceCardText.MaxLength.label, ServiceCardText.isAllowed(name) else {
            return nil
        }
        return name
    }
}
