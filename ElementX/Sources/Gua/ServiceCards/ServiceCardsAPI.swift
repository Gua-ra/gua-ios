//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum ServiceCardsError: Error, Equatable {
    /// There is no connection, or the service ended it.
    case notConnected
    case notFound
    case rateLimited(retryAfter: TimeInterval)
    case rejected(status: Int)
    /// No answer: the network, a redirect or a server error.
    case unavailable
    /// The answer breaks the format, so asking again would not help.
    case invalidAnswer
    case cancelled
}

/// What the service holds for one card now.
nonisolated struct ServiceCardSnapshot: Hashable, Codable, Sendable {
    /// What the message's pay button does for this person.
    enum PayMode: String, Codable, Sendable {
        case sheet, portal
        case hidden = "none"
    }
    
    let content: ServiceCardContent
    let pay: PayMode
    let asOf: Date
    let refreshAfter: TimeInterval
}

nonisolated struct ServiceConnectionGrant: Hashable, Sendable {
    let token: ServiceSecret
    let expiresIn: TimeInterval
}

// sourcery: AutoMockable
nonisolated protocol ServiceCardsAPIProtocol: Sendable {
    func connect(service: String, code: ServiceSecret, verifier: ServiceSecret) async -> Result<ServiceConnectionGrant, ServiceCardsError>
    func disconnect(service: String, token: ServiceSecret) async
    func card(ref: String, service: String, token: ServiceSecret) async -> Result<ServiceCardSnapshot, ServiceCardsError>
    func paymentSheet(service: String, token: ServiceSecret) async -> Result<ServicePaymentSheet, ServiceCardsError>
    func payment(ref: String, service: String, token: ServiceSecret) async -> Result<ServicePayment, ServiceCardsError>
    func paymentCode(ref: String, option: String, minor: Int64, service: String, token: ServiceSecret) async -> Result<ServicePaymentCodeAnswer, ServiceCardsError>
}

/// The service's API. Only the kind of a failure is logged: never an address, a token, a body or an amount.
final nonisolated class ServiceCardsAPI: ServiceCardsAPIProtocol {
    private struct ConnectBody: Encodable {
        let code: String
        let verifier: String
    }
    
    private struct PaymentCodeBody: Encodable {
        let option: String
        let minor: Int64
    }
    
    private static let basePath = "/api/gua/v1"
    private static let timeout: TimeInterval = 10
    private static let maxAnswerBytes = 32 * 1024
    private static let maxPaymentSheetBytes = 256 * 1024
    private static let retryAfterLimits = 1...3600
    private static let defaultRetryAfter = 60
    
    private let session: URLSession
    
    init(sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        sessionConfiguration.urlCache = nil
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.urlCredentialStorage = nil
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.httpCookieAcceptPolicy = .never
        sessionConfiguration.httpShouldSetCookies = false
        sessionConfiguration.timeoutIntervalForRequest = Self.timeout
        sessionConfiguration.timeoutIntervalForResource = Self.timeout
        session = URLSession(configuration: sessionConfiguration, delegate: ServiceCardsSessionDelegate(), delegateQueue: nil)
    }
    
    deinit {
        session.finishTasksAndInvalidate()
    }
    
    @concurrent func connect(service: String, code: ServiceSecret, verifier: ServiceSecret) async -> Result<ServiceConnectionGrant, ServiceCardsError> {
        await answer(to: "POST", "/connection", service: service, token: nil, body: ConnectBody(code: code.value, verifier: verifier.value))
            .flatMap { Self.read($0, as: ServiceConnectionGrant.init) }
    }
    
    @concurrent func disconnect(service: String, token: ServiceSecret) async {
        _ = await answer(to: "DELETE", "/connection", service: service, token: token)
    }
    
    @concurrent func card(ref: String, service: String, token: ServiceSecret) async -> Result<ServiceCardSnapshot, ServiceCardsError> {
        await answer(to: "GET", "/cards/\(ref)", service: service, token: token)
            .flatMap { Self.read($0, as: ServiceCardSnapshot.init) }
    }
    
    @concurrent func paymentSheet(service: String, token: ServiceSecret) async -> Result<ServicePaymentSheet, ServiceCardsError> {
        await answer(to: "GET", "/payment-sheet", service: service, token: token, maxBytes: Self.maxPaymentSheetBytes)
            .flatMap { Self.read($0, as: ServicePaymentSheet.init) }
    }
    
    @concurrent func payment(ref: String, service: String, token: ServiceSecret) async -> Result<ServicePayment, ServiceCardsError> {
        await answer(to: "GET", "/cards/\(ref)/payment", service: service, token: token)
            .flatMap { Self.read($0, as: ServicePayment.init) }
    }
    
    @concurrent func paymentCode(ref: String, option: String, minor: Int64, service: String, token: ServiceSecret) async -> Result<ServicePaymentCodeAnswer, ServiceCardsError> {
        await answer(to: "POST", "/cards/\(ref)/payment/code", service: service, token: token, body: PaymentCodeBody(option: option, minor: minor))
            .flatMap { answer in
                Self.read(answer) { object in
                    guard answer.status != 409 else {
                        return try ServicePaymentCodeAnswer(changed: object)
                    }
                    let code = try ServicePaymentCode(object)
                    // The person chose this amount, so a code for another one is no answer to it.
                    guard code.minor == minor else {
                        throw ServiceCardFormatError(field: "minor")
                    }
                    return .code(code)
                }
            }
    }
    
    // MARK: - Private
    
    private struct Answer {
        let status: Int
        let data: Data
    }
    
    private func answer(to method: String,
                        _ path: String,
                        service: String,
                        token: ServiceSecret?,
                        body: (any Encodable & Sendable)? = nil,
                        maxBytes: Int = ServiceCardsAPI.maxAnswerBytes) async -> Result<Answer, ServiceCardsError> {
        // A ref made of dots would climb out of its path when the address is normalised.
        guard let url = URL(string: service + Self.basePath + path), url.scheme == "https", url.standardized.path() == url.path() else {
            return .failure(.unavailable)
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        }
        
        do {
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(body)
            }
            
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse else {
                bytes.task.cancel()
                return .failure(.invalidAnswer)
            }
            // Before the size, because a refusal counts whatever comes with it: a 401 deletes the saved values.
            if let error = Self.error(for: response) {
                bytes.task.cancel()
                MXLog.error("The service refused a request: \(response.statusCode)")
                return .failure(error)
            }
            guard response.expectedContentLength <= maxBytes else {
                bytes.task.cancel()
                MXLog.error("The service announced more than \(maxBytes) bytes.")
                return .failure(.invalidAnswer)
            }
            
            var data = Data()
            for try await byte in bytes {
                guard data.count < maxBytes else {
                    bytes.task.cancel()
                    MXLog.error("The service sent more than \(maxBytes) bytes.")
                    return .failure(.invalidAnswer)
                }
                data.append(byte)
            }
            return .success(Answer(status: response.statusCode, data: data))
        } catch {
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else {
                return .failure(.cancelled)
            }
            MXLog.error("A request to the service failed: \((error as? URLError)?.code.rawValue ?? 0)")
            return .failure(.unavailable)
        }
    }
    
    /// A 409 has a body of its own, so it is read like a success.
    private static func error(for response: HTTPURLResponse) -> ServiceCardsError? {
        switch response.statusCode {
        case 200..<300, 409:
            return nil
        case 401:
            return .notConnected
        case 404:
            return .notFound
        case 429:
            let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) } ?? defaultRetryAfter
            return .rateLimited(retryAfter: TimeInterval(min(max(seconds, retryAfterLimits.lowerBound), retryAfterLimits.upperBound)))
        case 400..<500:
            return .rejected(status: response.statusCode)
        default:
            return .unavailable
        }
    }
    
    private static func read<Value>(_ answer: Answer, as read: (ServiceCardObject) throws -> Value) -> Result<Value, ServiceCardsError> {
        do {
            return try .success(read(ServiceCardObject(data: answer.data)))
        } catch {
            MXLog.error("Unusable answer from the service: \(error)")
            return .failure(.invalidAnswer)
        }
    }
}

/// Refuses every redirect, so a token never follows one to another address.
final nonisolated class ServiceCardsSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private nonisolated extension ServiceConnectionGrant {
    init(_ object: ServiceCardObject) throws {
        token = try object.token("token")
        let seconds = try object.required(object.integer("expires_in"), "expires_in")
        guard seconds > 0 else {
            throw ServiceCardFormatError(field: "expires_in")
        }
        expiresIn = TimeInterval(seconds)
    }
}

nonisolated extension ServiceCardSnapshot {
    private static let refreshLimits: ClosedRange<Int64> = 10...86400
    
    init(_ object: ServiceCardObject) throws {
        guard try object.integer("v") == 1 else {
            throw ServiceCardFormatError(field: "v")
        }
        content = try ServiceCardContent(object)
        pay = try object.required(object.string("pay").flatMap(PayMode.init), "pay")
        let milliseconds = try object.required(object.integer("as_of"), "as_of")
        asOf = Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
        let seconds = try object.required(object.integer("refresh_after"), "refresh_after")
        refreshAfter = TimeInterval(min(max(seconds, Self.refreshLimits.lowerBound), Self.refreshLimits.upperBound))
    }
}
