//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import MatrixRustSDK
import SwiftUI

typealias EncryptionResetScreenViewModelType = StateStoreViewModelV2<EncryptionResetScreenViewState, EncryptionResetScreenViewAction>

class EncryptionResetScreenViewModel: EncryptionResetScreenViewModelType, EncryptionResetScreenViewModelProtocol {
    private let clientProxy: ClientProxyProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private let actionsSubject: PassthroughSubject<EncryptionResetScreenViewModelAction, Never> = .init()
    var actionsPublisher: AnyPublisher<EncryptionResetScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    private var identityResetHandle: IdentityResetHandle?
    private var passwordCancellable: AnyCancellable?
    private var oAuthCancellable: AnyCancellable?
    private var resetGuard: IdentityResetGuardProtocol?
    private var runningReset: Task<Result<Void, Error>, Never>?
    private var isStopped = false
    private var hasReportedLanding = false
    private let approveReset: (URL, String) async -> Bool
    /// Bounds this screen's wait only; the reset call keeps running under the guard.
    private let resetCallCeiling: Duration
    
    init(clientProxy: ClientProxyProtocol,
         userIndicatorController: UserIndicatorControllerProtocol,
         approveReset: ((URL, String) async -> Bool)? = nil,
         resetCallCeiling: Duration = .seconds(20)) {
        self.clientProxy = clientProxy
        self.userIndicatorController = userIndicatorController
        self.approveReset = approveReset ?? { url, accessToken in await Self.approveFromApp(approvalURL: url, accessToken: accessToken) }
        self.resetCallCeiling = resetCallCeiling
        
        super.init(initialViewState: EncryptionResetScreenViewState(bindings: .init()))
        
        joinRunningReset()
        Task { await checkForOtherDevice() }
    }
    
    /// GUA FORK: a reset that an earlier screen started may still be running. It needs no second
    /// approval, and this screen is done when that reset lands.
    private func joinRunningReset() {
        guard let operation = clientProxy.runningIdentityReset else { return }
        runningReset = operation
        Task { [weak self] in
            let result = await operation.value
            guard let self else { return }
            switch result {
            case .success: reportLanded()
            case .failure: runningReset = nil
            }
        }
    }
    
    // MARK: - Recovery from another device
    
    /// GUA FORK: offers recovery from another device only when there is one to recover from: this
    /// device is missing keys that exist on the server (recovery is incomplete) AND another device
    /// of the account is signed by the current identity. Whether that device still holds the keys
    /// and answers is only learnt by trying; the flow says so plainly when it does not. Anything
    /// else, and the reset stays the only option.
    private func checkForOtherDevice() async {
        guard clientProxy.secureBackupController.recoveryState.value == .incomplete, case let .success(hasOtherDevice) = await clientProxy.hasDevicesToVerifyAgainst() else { return }
        MXLog.info("GUA-KEYSTORE: another device signed by the current identity exists: \(hasOtherDevice)")
        state.canRecoverFromOtherDevice = hasOtherDevice
    }
    
    // MARK: - Public
    
    override func process(viewAction: EncryptionResetScreenViewAction) {
        switch viewAction {
        case .reset:
            guard !state.isResetting else { return }
            state.bindings.alertInfo = .init(id: UUID(),
                                             title: UntranslatedL10n.guaEncryptionResetConfirmationTitle,
                                             message: UntranslatedL10n.guaEncryptionResetConfirmationMessage,
                                             primaryButton: .init(title: UntranslatedL10n.guaEncryptionResetConfirmationAction, role: .destructive) { [weak self] in
                                                 self?.confirmReset()
                                             },
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
        case .recoverFromOtherDevice:
            guard !state.isResetting else { return }
            actionsSubject.send(.recoverFromOtherDevice)
        case .cancel:
            actionsSubject.send(.cancel)
        }
    }
    
    func stop() {
        isStopped = true
        oAuthCancellable = nil
        Task {
            await identityResetHandle?.cancel()
            await resetGuard?.releaseIfIdle()
        }
    }
    
    // MARK: - Private
    
    private func confirmReset() {
        // Set synchronously, so a second press cannot get past the check while the approval is requested.
        guard !state.isResetting else { return }
        state.isResetting = true
        Task { await startResetFlow() }
    }
    
    /// GUA FORK: resetIdentity() deletes the key backup and secret storage as soon as it is called,
    /// so it only runs once the server has approved the reset.
    private func startResetFlow() async {
        if let runningReset {
            await awaitReset(runningReset)
            return
        }
        
        showLoadingIndicator()
        let approvalURL = await clientProxy.identityResetApprovalURL()
        hideLoadingIndicator()
        
        switch approvalURL {
        case let .success(.some(url)):
            await requestApproval(at: url)
        case .success(.none):
            await startPasswordReset()
        case .failure:
            state.isResetting = false
            showErrorToast()
        }
    }
    
    private func requestApproval(at url: URL) async {
        // GUA FORK: approve with the app's own access token first. The web sheet uses the
        // system browser's cookies, which may belong to another account.
        showFinishingIndicator()
        let isApproved = if let accessToken = clientProxy.accessToken {
            await approveReset(url, accessToken)
        } else {
            false
        }
        hideFinishingIndicator()
        
        guard !isStopped else { return }
        guard !isApproved else {
            await runApprovedReset()
            return
        }
        
        // Older servers: fall back to the web sheet. The approval page hands control back to the
        // app once the user has approved. The sheet closing by hand means no approval.
        let outcomePublisher = PassthroughSubject<OAuthAccountSettingsPresenter.Outcome, Never>()
        oAuthCancellable = outcomePublisher.sink { [weak self] outcome in
            guard let self else { return }
            oAuthCancellable = nil
            Task { await self.handleApprovalSheet(outcome: outcome) }
        }
        
        actionsSubject.send(.requestOAuthAuthorisation(url: url, completionPublisher: outcomePublisher))
    }
    
    /// The SDK deletes the key backup before the password is asked for. No Gua server uses password sign-in.
    private func startPasswordReset() async {
        showLoadingIndicator()
        
        defer {
            hideLoadingIndicator()
        }
        
        // GUA FORK: the guard must be held before resetIdentity() runs. See IdentityResetGuard.
        let resetGuard = await clientProxy.acquireIdentityResetGuard()
        self.resetGuard = resetGuard
        if let inFlight = resetGuard.inFlightReset {
            hideLoadingIndicator()
            await awaitReset(inFlight)
            return
        }
        
        switch await clientProxy.resetIdentity() {
        case .success(.none):
            // If the handle is missing then interactive authentication wasn't
            // necessary and the reset proceeded as normal
            await resetGuard.releaseIfIdle()
            actionsSubject.send(.resetFinished)
        case let .success(.some(handle)):
            IdentityResetPendingStore.markPending(for: clientProxy.userID)
            
            guard case .uiaa(let info) = handle.authType() else {
                MXLog.error("The server offers no approval page but asks for an approval.")
                await handle.cancel()
                await resetGuard.releaseIfIdle()
                state.isResetting = false
                showErrorToast()
                return
            }
            
            identityResetHandle = handle
            
            let passwordPublisher = PassthroughSubject<String, Never>()
            passwordCancellable = passwordPublisher.sink { [weak self] password in
                guard let self else { return }
                passwordCancellable = nil
                Task { await self.resetWith(password: password, session: info.session) }
            }
            
            actionsSubject.send(.requestPassword(passwordPublisher: passwordPublisher))
        case let .failure(error):
            MXLog.error("Failed resetting encryption with error \(error)")
            await resetGuard.releaseIfIdle()
            state.isResetting = false
            showErrorToast()
        }
    }
    
    func resetWith(password: String, session: String) async {
        guard let identityResetHandle, let resetGuard else {
            fatalError("Requested reset flow continuation without a stored handle")
        }
        
        let operation = resetGuard.runReset { [userID = clientProxy.userID] in
            try await identityResetHandle.reset(auth: .password(passwordDetails: .init(identifier: userID, password: password, session: session)))
        }
        self.identityResetHandle = nil
        await awaitReset(operation)
    }
    
    // MARK: Approval from the app's own session
    
    /// Asks the server to open the reset window for this account, authenticated with the
    /// session's own access token. Returns false when the server does not offer this (an
    /// older deployment) or refuses, in which case the web sheet is the fallback.
    static func approveFromApp(approvalURL: URL, accessToken: String, session: URLSession = .shared) async -> Bool {
        guard var components = URLComponents(url: approvalURL, resolvingAgainstBaseURL: false) else {
            return false
        }
        components.path = "/api/gua/identity-reset/allow"
        components.query = nil
        components.fragment = nil
        guard let endpoint = components.url else { return false }
        
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        do {
            let (_, response) = try await session.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { return false }
            // Any other success code comes from something other than the approval endpoint.
            if status == 204 {
                MXLog.info("GUA-KEYSTORE: reset approved from the app's own session.")
                return true
            }
            MXLog.warning("GUA-KEYSTORE: app-side approval answered \(status); falling back to the web sheet.")
            return false
        } catch {
            MXLog.warning("GUA-KEYSTORE: app-side approval failed (\(error)); falling back to the web sheet.")
            return false
        }
    }
    
    // MARK: Approval sheet outcome
    
    private func handleApprovalSheet(outcome: OAuthAccountSettingsPresenter.Outcome) async {
        actionsSubject.send(.dismissOAuthPresentation)
        
        switch outcome {
        case .dismissed:
            MXLog.info("GUA-KEYSTORE: approval sheet dismissed without approving; nothing was reset.")
            state.isResetting = false
            userIndicatorController.submitIndicator(UserIndicator(title: UntranslatedL10n.guaEncryptionResetNotApproved))
        case .returned:
            await runApprovedReset()
        }
    }
    
    private func runApprovedReset() async {
        let resetGuard = await clientProxy.acquireIdentityResetGuard()
        self.resetGuard = resetGuard
        if let inFlight = resetGuard.inFlightReset {
            await awaitReset(inFlight)
            return
        }
        
        // See IdentityResetPendingStore: from here on the setup banner must not repair around the reset.
        IdentityResetPendingStore.markPending(for: clientProxy.userID)
        
        let operation = resetGuard.runReset { [clientProxy] in
            // No handle means the server accepted the new identity at once, because the reset was already approved.
            guard let handle = try await clientProxy.resetIdentity().get() else { return }
            guard case .oAuth(let info) = handle.authType() else {
                await handle.cancel()
                throw URLError(.badServerResponse)
            }
            try await handle.reset(auth: .oAuth(session: info.session))
        }
        await awaitReset(operation)
    }
    
    private func awaitReset(_ operation: Task<Result<Void, Error>, Never>) async {
        runningReset = operation
        showFinishingIndicator()
        let outcome = await Self.race(operation, ceiling: resetCallCeiling)
        hideFinishingIndicator()
        
        switch outcome {
        case .landed:
            reportLanded()
        case let .failed(error):
            runningReset = nil
            MXLog.error("GUA-KEYSTORE: reset(auth:) failed: \(error)")
            state.isResetting = false
            userIndicatorController.submitIndicator(UserIndicator(title: UntranslatedL10n.guaEncryptionResetFailed))
        case .timedOut:
            MXLog.warning("GUA-KEYSTORE: reset(auth:) has not returned within \(resetCallCeiling); it keeps running under the guard.")
            state.isResetting = false
            userIndicatorController.submitIndicator(UserIndicator(title: UntranslatedL10n.guaEncryptionResetStillFinishing))
            
            Task { [weak self] in
                let result = await operation.value
                guard let self else { return }
                switch result {
                case .success:
                    reportLanded()
                case let .failure(error):
                    runningReset = nil
                    MXLog.error("GUA-KEYSTORE: reset(auth:) failed after the ceiling: \(error)")
                    userIndicatorController.submitIndicator(UserIndicator(title: UntranslatedL10n.guaEncryptionResetFailed))
                }
            }
        }
    }
    
    private func reportLanded() {
        guard !hasReportedLanding else { return }
        hasReportedLanding = true
        MXLog.info("GUA-KEYSTORE: the new identity is on the server; handing over to provisioning.")
        // isResetting stays set: the flow coordinator keeps this screen up while key storage is provisioned.
        actionsSubject.send(.resetFinished)
    }
    
    private enum ResetCallOutcome {
        case landed
        case failed(Error)
        case timedOut
    }
    
    /// Not a task group: a group waits for every child, and the child awaiting the call cannot be cancelled.
    private static func race(_ operation: Task<Result<Void, Error>, Never>, ceiling: Duration) async -> ResetCallOutcome {
        let gate = ResetOutcomeGate()
        
        return await withCheckedContinuation { (continuation: CheckedContinuation<ResetCallOutcome, Never>) in
            Task {
                switch await operation.value {
                case .success: gate.resume(continuation, with: .landed)
                case let .failure(error): gate.resume(continuation, with: .failed(error))
                }
            }
            Task {
                try? await Task.sleep(for: ceiling)
                gate.resume(continuation, with: .timedOut)
            }
        }
    }
    
    /// Resumes a continuation exactly once, whichever task gets there first.
    private final class ResetOutcomeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        
        func resume(_ continuation: CheckedContinuation<ResetCallOutcome, Never>, with outcome: ResetCallOutcome) {
            lock.lock()
            defer { lock.unlock() }
            guard !resumed else { return }
            resumed = true
            continuation.resume(returning: outcome)
        }
    }
    
    // MARK: Toasts and loading indicators
    
    private static let loadingIndicatorIdentifier = "\(EncryptionResetScreenViewModel.self)-Loading"
    private static let finishingIndicatorIdentifier = "\(EncryptionResetScreenViewModel.self)-Finishing"
    
    private func showLoadingIndicator() {
        userIndicatorController.submitIndicator(UserIndicator(id: Self.loadingIndicatorIdentifier,
                                                              type: .modal,
                                                              title: L10n.commonLoading,
                                                              persistent: true))
    }
    
    private func hideLoadingIndicator() {
        userIndicatorController.retractIndicatorWithId(Self.loadingIndicatorIdentifier)
    }
    
    private func showFinishingIndicator() {
        userIndicatorController.submitIndicator(UserIndicator(id: Self.finishingIndicatorIdentifier,
                                                              type: .modal,
                                                              title: UntranslatedL10n.guaEncryptionResetFinishing,
                                                              persistent: true))
    }
    
    private func hideFinishingIndicator() {
        userIndicatorController.retractIndicatorWithId(Self.finishingIndicatorIdentifier)
    }
    
    private func showErrorToast() {
        userIndicatorController.submitIndicator(UserIndicator(title: L10n.errorUnknown))
    }
}
