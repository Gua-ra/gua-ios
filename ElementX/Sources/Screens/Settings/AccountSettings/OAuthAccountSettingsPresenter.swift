//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AuthenticationServices

/// Presents a web authentication session that will display the user's account settings page.
///
/// A web authentication session is used so that the same session used for login is available
/// meaning that the user doesn't need to sign in again. `SFSafariViewController` doesn't
/// have access to this session, and for some reason `prefersEphemeralWebBrowserSession`
/// isn't sharing the session back to Safari.
class OAuthAccountSettingsPresenter: NSObject {
    private let accountURL: URL
    private let redirectURL: URL
    private let presentationAnchor: UIWindow
    private let appMediator: AppMediatorProtocol
    private let presenterHook: OAuthAccountSettingsPresenterHookProtocol
    
    typealias Continuation = AsyncStream<Result<Void, OAuthError>>.Continuation
    private let continuation: Continuation?
    
    /// Retained for the lifetime of the presentation so the session isn't cancelled early.
    private var session: ASWebAuthenticationSession?
    
    /// GUA FORK: outcome of the web authentication session.
    nonisolated enum Outcome {
        /// The page redirected to the callback URL, which indicates that the requested action was completed.
        case returned
        /// No callback was received, for example because the sheet was closed or the session failed to start.
        case dismissed
    }
    
    init(accountURL: URL,
         presentationAnchor: UIWindow,
         appMediator: AppMediatorProtocol,
         userSession: UserSessionProtocol,
         continuation: Continuation? = nil) {
        self.accountURL = accountURL
        redirectURL = userSession.userSettings.app.oAuthRedirectURL
        self.presentationAnchor = presentationAnchor
        self.appMediator = appMediator
        presenterHook = userSession.userHooks.oAuthAccountSettingsPresenterHook
        self.continuation = continuation
        
        super.init()
    }
    
    /// Presents a web authentication session for the supplied data.
    func start() {
        present(outcomeContinuation: nil)
    }
    
    /// GUA FORK: presents the web authentication session and returns its outcome after the sheet is dismissed.
    /// Callers that depend on the result, for example the identity reset approval, must check the outcome before continuing.
    func startAndWaitForOutcome() async -> Outcome {
        await withCheckedContinuation { (outcomeContinuation: CheckedContinuation<Outcome, Never>) in
            present(outcomeContinuation: outcomeContinuation)
        }
    }
    
    /// GUA FORK: closes the sheet if it is still presented and releases the session.
    func dismiss() {
        session?.cancel()
        session = nil
    }
    
    private func present(outcomeContinuation: CheckedContinuation<Outcome, Never>?) {
        let accountURL = presenterHook.update(accountURL)
        
        let session = ASWebAuthenticationSession(url: accountURL, callback: .oAuthRedirectURL(redirectURL)) { [continuation] callbackURL, error in
            outcomeContinuation?.resume(returning: callbackURL == nil ? .dismissed : .returned)
            
            guard let continuation else { return }
            
            if error?.isOAuthUserCancellation == true {
                continuation.yield(.failure(.userCancellation))
            } else {
                let errorDescription = error.map(String.init(describing:)) ?? "Unknown error"
                MXLog.error("A web authentication session error occurred: \(errorDescription)")
                continuation.yield(.failure(.unknown))
            }
            
            continuation.finish()
        }
        
        session.prefersEphemeralWebBrowserSession = false
        session.presentationContextProvider = self
        session.additionalHeaderFields = [
            "X-Element-User-Agent": UserAgentBuilder.makeASCIIUserAgent(),
            "Accept-Language": Bundle.guaAppLanguage
        ]
        
        if accountURL.scheme == "https" || accountURL.scheme == "http" {
            self.session = session
            session.start()
        } else {
            appMediator.open(accountURL)
            // The session does not report an outcome for a URL that opens outside the app.
            outcomeContinuation?.resume(returning: .dismissed)
        }
    }
}

// MARK: ASWebAuthenticationPresentationContextProviding

extension OAuthAccountSettingsPresenter: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        presentationAnchor
    }
}
