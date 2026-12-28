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

@MainActor
final class EncryptionResetFlowCoordinatorTests {
    private let userID = "@reset-flow:gua.example"
    
    isolated deinit {
        IdentityResetPendingStore.clear(for: userID)
    }
    
    @Test
    func keysThatArriveFromAnotherDeviceSettleAnEarlierResetThatFailed() async throws {
        IdentityResetPendingStore.markPending(for: userID)
        let recoveryState = CurrentValueSubject<SecureBackupRecoveryState, Never>(.incomplete)
        let secureBackup = SecureBackupControllerMock()
        secureBackup.underlyingRecoveryState = recoveryState.asCurrentValuePublisher()
        let clientProxy = ClientProxyMock(.init(userID: userID))
        clientProxy.underlyingSecureBackupController = secureBackup
        clientProxy.hasDevicesToVerifyAgainstReturnValue = .success(true)
        clientProxy.sessionVerificationController = SessionVerificationControllerProxyMock.configureMock()
        
        let navigationStackCoordinator = NavigationStackCoordinator()
        let flowCoordinator = EncryptionResetFlowCoordinator(parameters: .init(userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                                                               appMediator: AppMediatorMock(.init()),
                                                                               userIndicatorController: UserIndicatorControllerMock(),
                                                                               navigationStackCoordinator: navigationStackCoordinator,
                                                                               windowManger: WindowManagerMock()))
        flowCoordinator.start()
        
        let resetScreen = try #require(navigationStackCoordinator.rootCoordinator as? EncryptionResetScreenCoordinator)
        resetScreen.viewModel.context.send(viewAction: .recoverFromOtherDevice)
        let verificationScreen = try #require(navigationStackCoordinator.stackCoordinators.last as? SessionVerificationScreenCoordinator)
        let complete = deferFulfillment(flowCoordinator.actionsPublisher) { $0 == .resetComplete }
        verificationScreen.viewModel.context.send(viewAction: .done)
        try await Task.sleep(for: .milliseconds(100))
        #expect(IdentityResetPendingStore.isPending(for: userID))
        
        recoveryState.send(.enabled)
        try await complete.fulfill()
        
        #expect(!IdentityResetPendingStore.isPending(for: userID))
    }
}
