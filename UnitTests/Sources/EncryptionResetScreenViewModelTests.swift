//
// Copyright Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import XCTest

@MainActor
class EncryptionResetScreenViewModelTests: XCTestCase {
    private var clientProxy: ClientProxyMock!
    private var resetGuard: IdentityResetGuardMock!
    private var handle: IdentityResetHandleSDKMock!
    private var secureBackup: SecureBackupControllerMock!
    private var indicators: UserIndicatorControllerMock!
    private var viewModel: EncryptionResetScreenViewModel!
    private var cancellables: Set<AnyCancellable> = []

    private static let userID = "@reset:gua.example"
    private static let ceiling: Duration = .milliseconds(150)

    override func setUp() {
        AppSettings.resetAllSettings()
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
        handle.authTypeReturnValue = .oAuth(info: OAuthCrossSigningResetInfo(approvalUrl: Self.approvalURL.absoluteString))
        clientProxy.resetIdentityReturnValue = .success(nil)

        indicators = UserIndicatorControllerMock()
        makeViewModel(approved: true)
    }

    override func tearDown() {
        AppSettings.resetAllSettings()
        IdentityResetPendingStore.clear(for: Self.userID)
    }

    // MARK: - confirmation

    func testTheResetAsksForConfirmationFirst() async throws {
        viewModel.context.send(viewAction: .reset)
        try await Task.sleep(for: .milliseconds(200))

        let alert = try XCTUnwrap(viewModel.context.alertInfo)
        XCTAssertEqual(alert.primaryButton.role, .destructive)
        XCTAssertEqual(alert.secondaryButton?.role, .cancel)
        XCTAssertFalse(viewModel.context.viewState.isResetting)
        XCTAssertEqual(clientProxy.identityResetApprovalURLCallsCount, 0)
        assertNothingWasReset()
    }

    func testDismissingTheConfirmationResetsNothing() async throws {
        viewModel.context.send(viewAction: .reset)
        viewModel.context.alertInfo?.secondaryButton?.action?()
        viewModel.context.alertInfo = nil
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(clientProxy.identityResetApprovalURLCallsCount, 0)
        assertNothingWasReset()
    }

    // MARK: - no approval, nothing reset

    func testAnApprovalPageClosedByHandResetsNothing() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()
        assertNothingWasReset()

        completion.send(.dismissed)
        try await Task.sleep(for: .milliseconds(200))

        assertNothingWasReset()
        XCTAssertFalse(viewModel.context.viewState.isResetting, "the user can try again")
    }

    func testAnUnreadableApprovalAddressResetsNothing() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .failure(.sdkError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))

        try confirm()
        try await Task.sleep(for: .milliseconds(200))

        assertNothingWasReset()
        XCTAssertFalse(viewModel.context.viewState.isResetting)
    }

    func testClosingTheScreenWhileTheApprovalPageIsOpenResetsNothing() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()

        viewModel.stop()
        completion.send(.returned)
        try await Task.sleep(for: .milliseconds(200))

        assertNothingWasReset()
    }

    func testClosingTheScreenWhileTheApprovalIsRequestedResetsNothing() async throws {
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

    func testASecondPressWhileTheApprovalPageIsOpenStartsNothing() async throws {
        makeViewModel(approved: false)
        _ = try await confirmAndWaitForTheApprovalPage()
        viewModel.context.alertInfo = nil

        viewModel.context.send(viewAction: .reset)
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(viewModel.context.alertInfo)
        XCTAssertEqual(clientProxy.identityResetApprovalURLCallsCount, 1)
        assertNothingWasReset()
    }

    // MARK: - approved

    func testAnApprovedResetRunsUnderTheGuardAndIsMarkedPending() async throws {
        var order: [String] = []
        let resetGuard = try XCTUnwrap(resetGuard)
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
            XCTAssertTrue(IdentityResetPendingStore.isPending(for: Self.userID))
            return .success(nil)
        }

        try await confirmAndWaitForTheLanding()

        XCTAssertEqual(order, ["acquire", "runReset", "resetIdentity"])
        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 0, "a guard that ran the reset releases itself")
    }

    func testTheApprovalPageHandingBackStartsTheReset() async throws {
        makeViewModel(approved: false)
        let completion = try await confirmAndWaitForTheApprovalPage()

        let finished = deferFulfillment(viewModel.actionsPublisher) { if case .resetFinished = $0 { true } else { false } }
        completion.send(.returned)
        try await finished.fulfill()

        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 1)
    }

    func testAnApprovalTheServerHasNotSeenYetIsPolled() async throws {
        clientProxy.resetIdentityReturnValue = .success(handle)

        try await confirmAndWaitForTheLanding()

        XCTAssertEqual(handle.resetAuthCallsCount, 1)
        XCTAssertNil(handle.resetAuthReceivedAuth ?? nil)
    }

    func testAFailedResetStaysPendingAndCanBeRetried() async throws {
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        try confirm()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertFalse(viewModel.context.viewState.isResetting)
        XCTAssertTrue(IdentityResetPendingStore.isPending(for: Self.userID))

        clientProxy.resetIdentityReturnValue = .success(nil)
        try await confirmAndWaitForTheLanding()
        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 2)
    }

    func testAResetThatFailsRightAfterTheBackupIsDeletedStaysPending() async throws {
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))
        // The SDK only updates this once secret storage is off, which comes after the deletion.
        secureBackup.sdkRecoveryStateReturnValue = .incomplete
        try confirm()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 1)
        XCTAssertTrue(IdentityResetPendingStore.isPending(for: Self.userID))
    }

    // MARK: - the approval from the app's own session

    func testOnlyTheAnswerOfTheApprovalEndpointCounts() async {
        defer { OwnDevicesHTTPStub.reset() }
        for (status, isApproved) in [(204, true), (200, false), (404, false)] {
            OwnDevicesHTTPStub.respond { _ in (status, "") }
            let result = await EncryptionResetScreenViewModel.approveFromApp(approvalURL: Self.approvalURL,
                                                                             accessToken: "access-token",
                                                                             session: OwnDevicesHTTPStub.makeSession())
            XCTAssertEqual(result, isApproved, "\(status)")
        }
        XCTAssertEqual(OwnDevicesHTTPStub.requests.map(\.path), Array(repeating: "/api/gua/identity-reset/allow", count: 3))
        XCTAssertEqual(OwnDevicesHTTPStub.requests.first?.authorization, "Bearer access-token")
    }

    // MARK: - the UI ceiling

    func testTheCeilingReportsButDoesNotReleaseAndTheLandingIsReportedOnce() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .success(nil)
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink { if case .resetFinished = $0 { finishedCount += 1 } }.store(in: &cancellables)

        try confirm()
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertEqual(resetGuard.runResetCallsCount, 1)
        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 0, "the ceiling must not touch the guard")
        XCTAssertFalse(viewModel.context.viewState.isResetting, "the button comes back while the upload continues")
        XCTAssertEqual(finishedCount, 0)

        try confirm()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(clientProxy.identityResetApprovalURLCallsCount, 1, "a press during a running reset joins it")
        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 1)

        signal.fire()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(finishedCount, 1)
        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 0)
    }

    func testAFailureAfterTheCeilingIsNotALanding() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .failure(.sdkError(NSError(domain: "test", code: 1)))
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink { if case .resetFinished = $0 { finishedCount += 1 } }.store(in: &cancellables)

        try confirm()
        try await Task.sleep(for: .milliseconds(500))
        signal.fire()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(finishedCount, 0)
        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 0)
    }

    func testAnApprovalJoinsAResetAnEarlierScreenLeftRunning() async throws {
        let signal = TestSignal()
        resetGuard.inFlightReset = Task {
            await signal.wait()
            return .success(())
        }
        var finishedCount = 0
        viewModel.actionsPublisher.sink { if case .resetFinished = $0 { finishedCount += 1 } }.store(in: &cancellables)

        try confirm()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 0)

        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(finishedCount, 1)
    }

    func testAReopenedScreenJoinsTheRunningResetWithoutASecondApproval() async throws {
        let signal = TestSignal()
        clientProxy.runningIdentityReset = Task {
            await signal.wait()
            return .success(())
        }
        makeViewModel(approved: true)
        var finishedCount = 0
        viewModel.actionsPublisher.sink { if case .resetFinished = $0 { finishedCount += 1 } }.store(in: &cancellables)

        try confirm()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(viewModel.context.viewState.isResetting)
        XCTAssertEqual(clientProxy.identityResetApprovalURLCallsCount, 0)
        assertNothingWasReset()

        signal.fire()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(finishedCount, 1)
    }

    func testAReopenedScreenIsDoneWhenTheRunningResetLands() async throws {
        let signal = TestSignal()
        clientProxy.runningIdentityReset = Task {
            await signal.wait()
            return .success(())
        }
        makeViewModel(approved: true)

        let finished = deferFulfillment(viewModel.actionsPublisher) { if case .resetFinished = $0 { true } else { false } }
        signal.fire()
        try await finished.fulfill()
        assertNothingWasReset()
    }

    func testAReopenedScreenCanStartAgainWhenTheRunningResetFails() async throws {
        clientProxy.runningIdentityReset = Task { .failure(NSError(domain: "test", code: 1)) }
        makeViewModel(approved: true)
        try await Task.sleep(for: .milliseconds(100))

        try await confirmAndWaitForTheLanding()
        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 1)
    }

    func testTeardownOnlyAsksTheGuardToReleaseIfIdle() async throws {
        let signal = TestSignal()
        clientProxy.resetIdentityClosure = {
            await signal.wait()
            return .success(nil)
        }
        try confirm()
        try await Task.sleep(for: .milliseconds(300))

        viewModel.stop()
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 1)
        signal.fire()
    }

    // MARK: - servers without an approval page

    func testAServerWithoutAnApprovalPageAsksForThePassword() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .success(nil)
        handle.authTypeReturnValue = .uiaa
        clientProxy.resetIdentityReturnValue = .success(handle)

        let requested = deferFulfillment(viewModel.actionsPublisher) { if case .requestPassword = $0 { true } else { false } }
        try confirm()
        try await requested.fulfill()

        XCTAssertEqual(clientProxy.acquireIdentityResetGuardCallsCount, 1)
        XCTAssertEqual(resetGuard.runResetCallsCount, 0)
    }

    func testAFailedPasswordResetReleasesTheGuard() async throws {
        clientProxy.identityResetApprovalURLReturnValue = .success(nil)
        clientProxy.resetIdentityReturnValue = .failure(.sdkError(NSError(domain: "test", code: 1)))

        try confirm()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(resetGuard.releaseIfIdleCallsCount, 1)
        XCTAssertFalse(viewModel.context.viewState.isResetting)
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
        let confirmation = try XCTUnwrap(viewModel.context.alertInfo?.primaryButton.action)
        viewModel.context.alertInfo = nil
        confirmation()
    }

    private func confirmAndWaitForTheLanding() async throws {
        let finished = deferFulfillment(viewModel.actionsPublisher) { if case .resetFinished = $0 { true } else { false } }
        try confirm()
        try await finished.fulfill()
    }

    private func confirmAndWaitForTheApprovalPage() async throws -> PassthroughSubject<OIDCAccountSettingsPresenter.Outcome, Never> {
        var completion: PassthroughSubject<OIDCAccountSettingsPresenter.Outcome, Never>?
        let requested = deferFulfillment(viewModel.actionsPublisher) { action in
            guard case let .requestOIDCAuthorisation(url, publisher) = action else { return false }
            XCTAssertEqual(url, Self.approvalURL)
            completion = publisher
            return true
        }
        try confirm()
        try await requested.fulfill()
        return try XCTUnwrap(completion)
    }

    /// `resetIdentity()` is the call that deletes the key backup and secret storage.
    private func assertNothingWasReset(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(clientProxy.resetIdentityCallsCount, 0, file: file, line: line)
        XCTAssertEqual(clientProxy.acquireIdentityResetGuardCallsCount, 0, file: file, line: line)
        XCTAssertFalse(IdentityResetPendingStore.isPending(for: Self.userID), file: file, line: line)
    }

    private nonisolated static func run(_ operation: @escaping () async throws -> Void) -> Task<Result<Void, Error>, Never> {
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
