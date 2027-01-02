//
// Copyright Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

@MainActor
final class EncryptionResetScreenViewModelTests {
    private var clientProxy: ClientProxyMock!
    private var resetGuard: IdentityResetGuardMock!
    private var handle: IdentityResetHandleSDKMock!
    private var secureBackup: SecureBackupControllerMock!
    private var indicators: UserIndicatorControllerMock!
    private var viewModel: EncryptionResetScreenViewModel!
    private var cancellables: Set<AnyCancellable> = []
    
    private static let userID = "@reset:gua.example"
    private static let ceiling: Duration = .milliseconds(150)
    
    init() {
        cancellables = []
        clientProxy = ClientProxyMock(.init(userID: Self.userID))
        clientProxy.accessToken = "access-token"
        clientProxy.identityResetApprovalURLReturnValue = .success(Self.approvalURL)
        secureBackup = SecureBackupControllerMock()
        secureBackup.underlyingRecoveryState = CurrentValueSubject<SecureBackupRecoveryState, Never>(.disabled).asCurrentValuePublisher()
        clientProxy.underlyingSecureBackupController = secureBackup
        
        resetGuard = IdentityResetGuardMock()
        resetGuard.runResetClosure = { Self.run($0) }
        clientProxy.acquireIdentityResetGuardReturnValue = resetGuard
        
        handle = IdentityResetHandleSDKMock()
        handle.authTypeReturnValue = .oAuth(info: OAuthCrossSigningResetInfo(approvalUrl: Self.approvalURL.absoluteString, session: "session_token"))
        clientProxy.resetIdentityReturnValue = .success(nil)
        
        indicators = UserIndicatorControllerMock()
        makeViewModel(approved: true)
    }
    
    isolated deinit {
        IdentityResetPendingStore.clear(for: Self.userID)
    }
    
    @Test
    func resetRequiresConfirmation() async throws {
        viewModel.context.send(viewAction: .reset)
        try await Task.sleep(for: .milliseconds(200))
        
        let alert = try #require(viewModel.context.alertInfo)
        #expect(alert.primaryButton.role == .destructive)
        #expect(alert.secondaryButton?.role == .cancel)
        #expect(!viewModel.context.viewState.isResetting)
        #expect(clientProxy.identityResetApprovalURLCallsCount == 0)
        assertNothingWasReset()
    }
    
    @Test
    func cancellingConfirmationDoesNotReset() async throws {
        viewModel.context.send(viewAction: .reset)
        viewModel.context.alertInfo?.secondaryButton?.action?()
        viewModel.context.alertInfo = nil
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(clientProxy.identityResetApprovalURLCallsCount == 0)
        assertNothingWasReset()
    }
    
    @Test
    func dismissingApprovalPageDoesNotReset() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        assertNothingWasReset()
        
        completion.send(.dismissed)
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
        #expect(!viewModel.context.viewState.isResetting, "the reset can be retried")
    }
    
    @Test
    func doesNotResetWhenApprovalURLRequestFails() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .failure(.sdkError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        
        try confirm()
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
        #expect(!viewModel.context.viewState.isResetting)
    }
    
    @Test
    func stoppingScreenWhileApprovalPageIsOpenDoesNotReset() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        
        viewModel.stop()
        completion.send(.returned)
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
    }
    
    @Test
    func stoppingScreenWhileApprovalRequestIsInFlightDoesNotReset() async throws {
        let signal = TestSignal()
        makeViewModel { _, _ in
            await signal.wait()
            return true
        }
        
        try confirm()
        try await Task.sleep(for: .milliseconds(100))
        viewModel.stop()
        signal.fire()
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
    }
    
    @Test
    func ignoresResetActionWhileApprovalPageIsOpen() async throws {
        makeViewModel(approved: false)
        _ = try await confirmAndWaitForTheApprovalPage()
        viewModel.context.alertInfo = nil
        
        viewModel.context.send(viewAction: .reset)
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(viewModel.context.alertInfo == nil)
        #expect(clientProxy.identityResetApprovalURLCallsCount == 1)
        assertNothingWasReset()
    }
    
    @Test
    func resetRunsUnderGuardAfterApprovalAndIsMarkedPending() async throws {
        var order: [String] = []
        makeViewModel { _, _ in
            order.append("approval")
            return true
        }
        let resetGuard = try #require(resetGuard)
        clientProxy.acquireIdentityResetGuardClosure = {
            order.append("acquire")
            return resetGuard
        }
        resetGuard.runResetClosure = { operation in
            order.append("runReset")
            return Self.run(operation)
        }
        clientProxy.resetIdentityClosure = {
            order.append("resetIdentity")
            #expect(IdentityResetPendingStore.isPending(for: Self.userID))
            return .success(nil)
        }
        
        try await confirmAndWaitForTheLanding()
        
        #expect(order == ["approval", "acquire", "runReset", "resetIdentity"])
        #expect(resetGuard.releaseIfIdleCallsCount == 0, "the guard releases itself after running a reset")
    }
    
    @Test
    func returningFromApprovalPageStartsReset() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        
        let finished = deferFulfillment(viewModel.actionsPublisher) {
            if case .resetFinished = $0 {
                true
            } else {
                false
            }
        }
        completion.send(.returned)
        try await finished.fulfill()
        
        #expect(clientProxy.resetIdentityCallsCount == 1)
    }
    
    @Test
    func completesOAuthHandleWhenServerStillRequiresApproval() async throws {
        clientProxy.resetIdentityReturnValue = .success(handle)
        
        try await confirmAndWaitForTheLanding()
        
        #expect(handle.resetAuthCallsCount == 1)
        #expect(handle.resetAuthReceivedAuth == .oAuth(session: "session_token"))
    }
    
    @Test
    func failedResetStaysPendingAndCanBeRetried() async throws {
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(!viewModel.context.viewState.isResetting)
        #expect(IdentityResetPendingStore.isPending(for: Self.userID))
        
        clientProxy.resetIdentityReturnValue = .success(nil)
        try await confirmAndWaitForTheLanding()
        #expect(clientProxy.resetIdentityCallsCount == 2)
    }
    
    @Test
    func resetFailingAfterBackupDeletionStaysPending() async throws {
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        // The SDK deletes the backup before it disables secret storage and updates the recovery state.
        secureBackup.sdkRecoveryStateReturnValue = .incomplete
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(clientProxy.resetIdentityCallsCount == 1)
        #expect(IdentityResetPendingStore.isPending(for: Self.userID))
    }
    
    @Test
    func approveFromAppAcceptsOnlyStatus204() async {
        defer { OwnDevicesHTTPStub.reset() }
        for (status, isApproved) in [(204, true), (200, false), (404, false)] {
            OwnDevicesHTTPStub.respond { _ in (status, "") }
            let result = await EncryptionResetScreenViewModel.approveFromApp(approvalURL: Self.approvalURL,
                                                                             accessToken: "access-token",
                                                                             session: OwnDevicesHTTPStub.makeSession())
            #expect(result == isApproved, "\(status)")
        }
        #expect(OwnDevicesHTTPStub.requests.map(\.path) == Array(repeating: "/api/gua/identity-reset/allow", count: 3))
        #expect(OwnDevicesHTTPStub.requests.first?.authorization == "Bearer access-token")
    }
    
    @Test
    func resetTimeoutKeepsGuardAndReportsCompletionOnce() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .success(nil)
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink {
            if case .resetFinished = $0 {
                finishedCount += 1
            }
        }.store(in: &cancellables)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(500))
        
        #expect(resetGuard.runResetCallsCount == 1)
        #expect(resetGuard.releaseIfIdleCallsCount == 0, "the timeout must not release the guard")
        #expect(!viewModel.context.viewState.isResetting, "the reset button is enabled again after the timeout")
        #expect(finishedCount == 0)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(100))
        #expect(clientProxy.identityResetApprovalURLCallsCount == 1, "a second reset action joins the running reset")
        #expect(clientProxy.resetIdentityCallsCount == 1)
        
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(finishedCount == 1)
        #expect(resetGuard.releaseIfIdleCallsCount == 0)
    }
    
    @Test
    func resetFailureAfterTimeoutDoesNotReportCompletion() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .failure(.sdkError(NSError(domain: "test", code: 1)))
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink {
            if case .resetFinished = $0 {
                finishedCount += 1
            }
        }.store(in: &cancellables)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(500))
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(finishedCount == 0)
        #expect(resetGuard.releaseIfIdleCallsCount == 0)
    }
    
    @Test
    func approvalJoinsResetAlreadyInFlight() async throws {
        let signal = TestSignal()
        resetGuard.inFlightReset = Task {
            await signal.wait()
            return .success(())
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink {
            if case .resetFinished = $0 {
                finishedCount += 1
            }
        }.store(in: &cancellables)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        #expect(clientProxy.resetIdentityCallsCount == 0)
        
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        #expect(finishedCount == 1)
    }
    
    @Test
    func reopenedScreenJoinsRunningResetWithoutNewApproval() async throws {
        let signal = TestSignal()
        clientProxy.runningIdentityReset = Task {
            await signal.wait()
            return .success(())
        }
        makeViewModel(approved: true)
        var finishedCount = 0
        viewModel.actionsPublisher.sink {
            if case .resetFinished = $0 {
                finishedCount += 1
            }
        }.store(in: &cancellables)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.context.viewState.isResetting)
        #expect(clientProxy.identityResetApprovalURLCallsCount == 0)
        assertNothingWasReset()
        
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        #expect(finishedCount == 1)
    }
    
    @Test
    func reopenedScreenFinishesWhenRunningResetSucceeds() async throws {
        let signal = TestSignal()
        clientProxy.runningIdentityReset = Task {
            await signal.wait()
            return .success(())
        }
        makeViewModel(approved: true)
        
        let finished = deferFulfillment(viewModel.actionsPublisher) {
            if case .resetFinished = $0 {
                true
            } else {
                false
            }
        }
        signal.fire()
        try await finished.fulfill()
        assertNothingWasReset()
    }
    
    @Test
    func reopenedScreenCanRestartAfterRunningResetFails() async throws {
        clientProxy.runningIdentityReset = Task { .failure(NSError(domain: "test", code: 1)) }
        makeViewModel(approved: true)
        try await Task.sleep(for: .milliseconds(100))
        
        try await confirmAndWaitForTheLanding()
        #expect(clientProxy.resetIdentityCallsCount == 1)
    }
    
    @Test
    func stoppingScreenReleasesGuardOnlyIfIdle() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .success(nil)
        }
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        viewModel.stop()
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(resetGuard.releaseIfIdleCallsCount == 1)
        signal.fire()
    }
    
    @Test
    func requestsPasswordWhenServerHasNoApprovalPage() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .success(nil)
        handle.authTypeReturnValue = .uiaa(info: UiaaCrossSigningResetInfo(session: "session_token"))
        clientProxy.resetIdentityReturnValue = .success(handle)
        
        let requested = deferFulfillment(viewModel.actionsPublisher) {
            if case .requestPassword = $0 {
                true
            } else {
                false
            }
        }
        try confirm()
        try await requested.fulfill()
        
        #expect(clientProxy.acquireIdentityResetGuardCallsCount == 1)
        #expect(resetGuard.runResetCallsCount == 0)
    }
    
    @Test
    func failedPasswordResetReleasesGuard() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .success(nil)
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(resetGuard.releaseIfIdleCallsCount == 1)
        #expect(!viewModel.context.viewState.isResetting)
    }
    
    private static let approvalURL: URL = "https://account.example.org/?action=org.matrix.cross_signing_reset"
    
    private func makeViewModel(approved: Bool) {
        makeViewModel { _, _ in approved }
    }
    
    private func makeViewModel(approveReset: @escaping (URL, String) async -> Bool) {
        viewModel = EncryptionResetScreenViewModel(clientProxy: clientProxy,
                                                   userIndicatorController: indicators,
                                                   approveReset: approveReset,
                                                   resetCallCeiling: Self.ceiling)
    }
    
    private func confirm() throws {
        viewModel.context.send(viewAction: .reset)
        let confirmation = try #require(viewModel.context.alertInfo?.primaryButton.action)
        viewModel.context.alertInfo = nil
        confirmation()
    }
    
    private func confirmAndWaitForTheLanding() async throws {
        let finished = deferFulfillment(viewModel.actionsPublisher) {
            if case .resetFinished = $0 {
                true
            } else {
                false
            }
        }
        try confirm()
        try await finished.fulfill()
    }
    
    private func confirmAndWaitForTheApprovalPage() async throws -> PassthroughSubject<OAuthAccountSettingsPresenter.Outcome, Never> {
        var completion: PassthroughSubject<OAuthAccountSettingsPresenter.Outcome, Never>?
        let requested = deferFulfillment(viewModel.actionsPublisher) { action in
            guard case let .requestOAuthAuthorisation(url, publisher) = action else { return false }
            #expect(url == Self.approvalURL)
            completion = publisher
            return true
        }
        try confirm()
        try await requested.fulfill()
        return try #require(completion)
    }
    
    private func assertNothingWasReset(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(clientProxy.resetIdentityCallsCount == 0, sourceLocation: sourceLocation)
        #expect(clientProxy.acquireIdentityResetGuardCallsCount == 0, sourceLocation: sourceLocation)
        #expect(!IdentityResetPendingStore.isPending(for: Self.userID), sourceLocation: sourceLocation)
    }
    
    private static func run(_ operation: @escaping () async throws -> Void) -> Task<Result<Void, Error>, Never> {
        Task {
            do {
                try await operation()
                return .success(())
            } catch {
                return .failure(error)
            }
        }
    }
}
