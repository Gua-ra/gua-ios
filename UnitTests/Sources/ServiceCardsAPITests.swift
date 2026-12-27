//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@Suite(.serialized)
struct ServiceCardsAPITests {
    private let service = "https://craft.example.org"
    private let token = ServiceSecret("token-value")
    private let cardPath = "/api/gua/v1/cards/pottery"
    private let api = ServiceCardsAPI(sessionConfiguration: StickersHTTPStub.sessionConfiguration())
    
    init() {
        StickersHTTPStub.reset()
    }
    
    // MARK: - Requests
    
    @Test
    func readsACard() async throws {
        respond(ServicePaymentFixtures.card)
        let snapshot = try await card().get()
        
        #expect(snapshot.pay == .sheet)
        #expect(snapshot.asOf == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(snapshot.refreshAfter == 300)
        #expect(snapshot.content.value?.text == "1.210,00")
        #expect(snapshot.content.progress == 56)
        
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://craft.example.org/api/gua/v1/cards/pottery")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-value")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }
    
    @Test
    func connects() async throws {
        StickersHTTPStub.respond(path: "/api/gua/v1/connection", body: "{\"token\":\"new-token\",\"expires_in\":7776000}")
        let grant = try await api.connect(service: service, code: ServiceSecret("code"), verifier: ServiceSecret("verifier")).get()
        
        #expect(grant == ServiceConnectionGrant(token: ServiceSecret("new-token"), expiresIn: 7_776_000))
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(body(of: request) == .object(["code": .string("code"), "verifier": .string("verifier")]))
    }
    
    @Test(arguments: ["{}", "{\"token\":\"a b\",\"expires_in\":1}", "{\"token\":\"a\\nb\",\"expires_in\":1}", "{\"token\":\"\",\"expires_in\":1}", "{\"token\":\"a\",\"expires_in\":0}", "{\"token\":\"a\"}"])
    func aBrokenConnection(body: String) async {
        StickersHTTPStub.respond(path: "/api/gua/v1/connection", body: body)
        #expect(await api.connect(service: service, code: ServiceSecret("code"), verifier: ServiceSecret("verifier")) == .failure(.invalidAnswer))
    }
    
    @Test
    func disconnects() async throws {
        StickersHTTPStub.respond(path: "/api/gua/v1/connection", status: 204, body: "")
        await api.disconnect(service: service, token: token)
        
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.httpMethod == "DELETE")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-value")
    }
    
    @Test
    func readsAPayment() async throws {
        respond(ServicePaymentFixtures.payment, path: cardPath + "/payment")
        #expect(try await api.payment(ref: "pottery", service: service, token: token).get().options.count == 2)
    }
    
    @Test
    func readsAPaymentSheetLargerThanOtherAnswers() async throws {
        let sheet = ServicePaymentFixtures.sheet.setting("padding", to: .string(String(repeating: "a", count: 200 * 1024)))
        respond(sheet, path: "/api/gua/v1/payment-sheet")
        #expect(try await api.paymentSheet(service: service, token: token).get().apps.count == 2)
        
        respond(sheet.setting("padding", to: .string(String(repeating: "a", count: 256 * 1024))), path: "/api/gua/v1/payment-sheet")
        #expect(await api.paymentSheet(service: service, token: token) == .failure(.invalidAnswer))
    }
    
    @Test
    func readsACode() async throws {
        respond(ServicePaymentFixtures.code, path: cardPath + "/payment/code")
        guard case .code(let code) = try await paymentCode().get() else {
            Issue.record("The answer should be a code.")
            return
        }
        #expect(code.minor == 121_000)
        
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(body(of: request) == .object(["option": .string("all"), "minor": .int(121_000)]))
    }
    
    @Test
    func aCodeForAnotherAmountIsRefused() async {
        respond(ServicePaymentFixtures.code, path: cardPath + "/payment/code")
        #expect(await paymentCode(minor: 121_001) == .failure(.invalidAnswer))
    }
    
    // MARK: - Statuses
    
    @Test
    func aChangedAmount() async throws {
        respond(ServicePaymentFixtures.changed, path: cardPath + "/payment/code", status: 409)
        guard case .changed(let message, let payment) = try await paymentCode().get() else {
            Issue.record("The answer should say what changed.")
            return
        }
        #expect(message == "The amount changed")
        #expect(payment.options.count == 2)
    }
    
    @Test
    func aBrokenConflict() async {
        respond(ServicePaymentFixtures.changed.setting("error", to: .string("other")), path: cardPath + "/payment/code", status: 409)
        #expect(await paymentCode() == .failure(.invalidAnswer))
        // Only the code has a conflict of its own.
        respond(ServicePaymentFixtures.changed, status: 409)
        #expect(await card() == .failure(.invalidAnswer))
    }
    
    @Test(arguments: [(400, ServiceCardsError.rejected(status: 400)), (401, .notConnected), (403, .rejected(status: 403)), (404, .notFound), (413, .rejected(status: 413)),
                      (500, .unavailable), (503, .unavailable), (302, .unavailable)])
    func statuses(status: Int, error: ServiceCardsError) async {
        // A usable body never makes up for the status.
        respond(ServicePaymentFixtures.card, status: status)
        #expect(await card() == .failure(error))
    }
    
    @Test(arguments: [("30", 30), (nil, 60), ("0", 1), ("-5", 1), ("999999", 3600), ("soon", 60), ("nan", 60)])
    func rateLimit(header: String?, retryAfter: TimeInterval) async {
        StickersHTTPStub.respond(path: cardPath, status: 429, body: "", headers: header.map { ["Retry-After": $0] } ?? [:])
        #expect(await card() == .failure(.rateLimited(retryAfter: retryAfter)))
    }
    
    @Test
    func redirectsAreNotFollowed() async throws {
        let url = try #require(URL(string: service + cardPath))
        let session = URLSession(configuration: StickersHTTPStub.sessionConfiguration())
        defer { session.invalidateAndCancel() }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil))
        let request = await withCheckedContinuation { continuation in
            ServiceCardsSessionDelegate().urlSession(session, task: session.dataTask(with: url), willPerformHTTPRedirection: response, newRequest: URLRequest(url: url)) {
                continuation.resume(returning: $0)
            }
        }
        #expect(request == nil)
    }
    
    // MARK: - Hostile answers
    
    @Test
    func anAnswerThatIsTooLarge() async {
        respond(ServicePaymentFixtures.card.setting("padding", to: .string(String(repeating: "a", count: 32 * 1024))))
        #expect(await card() == .failure(.invalidAnswer))
    }
    
    @Test(arguments: [(200, ServiceCardsError.invalidAnswer), (401, .notConnected), (404, .notFound), (429, .rateLimited(retryAfter: 60))])
    func aRefusalCountsWhateverSizeItAnnounces(status: Int, error: ServiceCardsError) async {
        StickersHTTPStub.respond(path: cardPath, status: status, body: ServicePaymentFixtures.card.jsonString, headers: ["Content-Length": "1000000"])
        #expect(await card() == .failure(error))
    }
    
    @Test(arguments: ["", "[]", "null", "{", "<html></html>", "{\"v\":1}"])
    func anAnswerThatIsNoCard(body: String) async {
        StickersHTTPStub.respond(path: cardPath, body: body)
        #expect(await card() == .failure(.invalidAnswer))
    }
    
    @Test
    func brokenCards() async {
        let valid = ServicePaymentFixtures.card
        for value in [valid.setting("v", to: .int(2)), valid.setting("pay", to: .string("other")), valid.setting("pay", to: nil), valid.setting("as_of", to: .string("now")),
                      valid.setting("refresh_after", to: nil), valid.setting("title", to: nil), valid.setting("note", to: .string("see https://craft.example.org"))] {
            respond(value)
            #expect(await card() == .failure(.invalidAnswer), "\(value)")
        }
    }
    
    @Test
    func theRefreshIntervalHasLimits() async throws {
        respond(ServicePaymentFixtures.card.setting("refresh_after", to: .int(0)))
        #expect(try await card().get().refreshAfter == 10)
        respond(ServicePaymentFixtures.card.setting("refresh_after", to: .int(.max)))
        #expect(try await card().get().refreshAfter == 86400)
    }
    
    @Test(arguments: [".", ".."])
    func aRefCannotLeaveItsPath(ref: String) async {
        #expect(await api.card(ref: ref, service: service, token: token) == .failure(.unavailable))
        #expect(StickersHTTPStub.requests.isEmpty)
    }
    
    @Test
    func aTokenOnlyTravelsOverHTTPS() async {
        #expect(await api.card(ref: "pottery", service: "http://craft.example.org", token: token) == .failure(.unavailable))
        #expect(StickersHTTPStub.requests.isEmpty)
    }
    
    @Test
    func aCancelledRequest() async {
        respond(ServicePaymentFixtures.card)
        let task = Task { await card() }
        task.cancel()
        #expect(await task.value == .failure(.cancelled))
    }
    
    @Test
    func secretsAreNotPrinted() {
        let grant = ServiceConnectionGrant(token: token, expiresIn: 1)
        for text in ["\(token)", String(reflecting: token), "\(grant)", String(reflecting: grant), String(describing: Optional(token))] {
            #expect(!text.contains(token.value))
        }
        var dumped = ""
        dump(grant, to: &dumped)
        #expect(!dumped.contains(token.value))
    }
    
    // MARK: - Private
    
    private func respond(_ value: JSONValue, path: String? = nil, status: Int = 200) {
        StickersHTTPStub.respond(path: path ?? cardPath, status: status, body: value.jsonString)
    }
    
    private func card() async -> Result<ServiceCardSnapshot, ServiceCardsError> {
        await api.card(ref: "pottery", service: service, token: token)
    }
    
    private func paymentCode(minor: Int64 = 121_000) async -> Result<ServicePaymentCodeAnswer, ServiceCardsError> {
        await api.paymentCode(ref: "pottery", option: "all", minor: minor, service: service, token: token)
    }
    
    /// URLSession hands the body to a URLProtocol as a stream.
    private func body(of request: URLRequest) -> JSONValue? {
        guard let stream = request.httpBodyStream else {
            return request.httpBody.flatMap { JSONValue(jsonString: String(data: $0, encoding: .utf8)) }
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer.prefix(count))
        }
        return JSONValue(jsonString: String(data: data, encoding: .utf8))
    }
}
