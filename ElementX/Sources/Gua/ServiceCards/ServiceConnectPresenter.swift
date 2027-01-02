//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import AuthenticationServices

// sourcery: AutoMockable
protocol ServiceConnectPresenterProtocol {
    func present(_ url: URL) async -> Result<URL, ServiceConnectError>
}

/// Uses the shared browser session to keep the user signed in to the service.
final class ServiceConnectPresenter: NSObject, ServiceConnectPresenterProtocol {
    private let presentationAnchor: UIWindow
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<Result<URL, ServiceConnectError>, Never>?
    private let language: String
    
    init(presentationAnchor: UIWindow, language: String? = nil) {
        self.presentationAnchor = presentationAnchor
        self.language = language ?? Bundle.guaAppLanguage
        super.init()
    }
    
    func present(_ url: URL) async -> Result<URL, ServiceConnectError> {
        guard continuation == nil else {
            return .failure(.busy)
        }
        
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            
            let callback = ASWebAuthenticationSession.Callback.https(host: ServiceConnectAttempt.returnHost, path: ServiceConnectAttempt.returnPath)
            let session = ASWebAuthenticationSession(url: url, callback: callback) { [weak self] returnURL, error in
                if let returnURL {
                    self?.finish(.success(returnURL))
                } else {
                    let isCancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    self?.finish(.failure(isCancelled ? .cancelled : .failed))
                }
            }
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self
            session.additionalHeaderFields = ["Accept-Language": language]
            self.session = session
            
            if !session.start() {
                finish(.failure(.failed))
            }
        }
    }
    
    /// Can be called twice because a session that fails to start may also invoke its completion handler. The continuation must be resumed
    /// only once.
    private func finish(_ result: Result<URL, ServiceConnectError>) {
        continuation?.resume(returning: result)
        continuation = nil
        session = nil
    }
}

extension ServiceConnectPresenter: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        presentationAnchor
    }
}
