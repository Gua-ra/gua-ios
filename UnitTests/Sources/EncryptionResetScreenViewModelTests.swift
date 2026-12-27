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
    
    // MARK: - confirmation
    
    @Test
    func theResetAsksForConfirmationFirst() async throws {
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
    func dismissingTheConfirmationResetsNothing() async throws {
        viewModel.context.send(viewAction: .reset)
        viewModel.context.alertInfo?.secondaryButton?.action?()
        viewModel.context.alertInfo = nil
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(clientProxy.identityResetApprovalURLCallsCount == 0)
        assertNothingWasReset()
    }
    
    // MARK: - no approval, nothing reset
    
    @Test
    func anApprovalPageClosedByHandResetsNothing() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        assertNothingWasReset()
        
        completion.send(.dismissed)
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
        #expect(!viewModel.context.viewState.isResetting, "the user can try again")
    }
    
    @Test
    func anUnreadableApprovalAddressResetsNothing() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .failure(.sdkError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        
        try confirm()
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
        #expect(!viewModel.context.viewState.isResetting)
    }
    
    @Test
    func closingTheScreenWhileTheApprovalPageIsOpenResetsNothing() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        
        viewModel.stop()
        completion.send(.returned)
        try await Task.sleep(for: .milliseconds(200))
        
        assertNothingWasReset()
    }
    
    @Test
    func closingTheScreenWhileTheApprovalIsRequestedResetsNothing() async throws {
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
    func aSecondPressWhileTheApprovalPageIsOpenStartsNothing() async throws {
        makeViewModel(approved: false)
        _ = try await confirmAndWaitForTheApprovalPage()
        viewModel.context.alertInfo = nil
        
        viewModel.context.send(viewAction: .reset)
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(viewModel.context.alertInfo == nil)
        #expect(clientProxy.identityResetApprovalURLCallsCount == 1)
        assertNothingWasReset()
    }
    
    // MARK: - approved
    
    @Test
    func theResetRunsAfterTheApprovalUnderTheGuardAndIsMarkedPending() async throws {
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
        #expect(resetGuard.releaseIfIdleCallsCount == 0, "a guard that ran the reset releases itself")
    }
    
    @Test
    func theApprovalPageHandingBackStartsTheReset() async throws {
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
    func anApprovalTheServerHasNotSeenYetIsPolled() async throws {
        clientProxy.resetIdentityReturnValue = .success(handle)
        
        try await confirmAndWaitForTheLanding()
        
        #expect(handle.resetAuthCallsCount == 1)
        #expect(handle.resetAuthReceivedAuth == .oAuth(session: "session_token"))
    }
    
    @Test
    func aFailedResetStaysPendingAndCanBeRetried() async throws {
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
    func aResetThatFailsRightAfterTheBackupIsDeletedStaysPending() async throws {
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        // The SDK only updates this once secret storage is off, which comes after the deletion.
        secureBackup.sdkRecoveryStateReturnValue = .incomplete
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(clientProxy.resetIdentityCallsCount == 1)
        #expect(IdentityResetPendingStore.isPending(for: Self.userID))
    }
    
    // MARK: - the approval from the app's own session
    
    @Test
    func onlyTheAnswerOfTheApprovalEndpointCounts() async {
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
    
    // MARK: - the UI ceiling
    
    @Test
    func theCeilingReportsButDoesNotReleaseAndTheLandingIsReportedOnce() async throws {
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
        #expect(resetGuard.releaseIfIdleCallsCount == 0, "the ceiling must not touch the guard")
        #expect(!viewModel.context.viewState.isResetting, "the button comes back while the upload continues")
        #expect(finishedCount == 0)
        
        try confirm()
        try await Task.sleep(for: .milliseconds(100))
        #expect(clientProxy.identityResetApprovalURLCallsCount == 1, "a press during a running reset joins it")
        #expect(clientProxy.resetIdentityCallsCount == 1)
        
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(finishedCount == 1)
        #expect(resetGuard.releaseIfIdleCallsCount == 0)
    }
    
    @Test
    func aFailureAfterTheCeilingIsNotALanding() async throws {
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
    func anApprovalJoinsAResetAnEarlierScreenLeftRunning() async throws {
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
    func aReopenedScreenJoinsTheRunningResetWithoutASecondApproval() async throws {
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
    func aReopenedScreenIsDoneWhenTheRunningResetLands() async throws {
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
    func aReopenedScreenCanStartAgainWhenTheRunningResetFails() async throws {
        clientProxy.runningIdentityReset = Task { .failure(NSError(domain: "test", code: 1)) }
        makeViewModel(approved: true)
        try await Task.sleep(for: .milliseconds(100))
        
        try await confirmAndWaitForTheLanding()
        #expect(clientProxy.resetIdentityCallsCount == 1)
    }
    
    @Test
    func teardownOnlyAsksTheGuardToReleaseIfIdle() async throws {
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
    
    // MARK: - servers without an approval page
    
    @Test
    func aServerWithoutAnApprovalPageAsksForThePassword() async throws {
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
    func aFailedPasswordResetReleasesTheGuard() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .success(nil)
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        
        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(resetGuard.releaseIfIdleCallsCount == 1)
        #expect(!viewModel.context.viewState.isResetting)
    }
    
    // MARK: - helpers
    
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
    
    /// `resetIdentity()` is the call that deletes the key backup and secret storage.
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
