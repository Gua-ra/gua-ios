//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
final class GifProvidersTests {
    private static let wellKnown = #"{"global.gua.gif_service":{"v":1,"id":"gua","name":"Gua","base_url":"https://gifs.example.org/v1/","media_hosts":["gifs.example.org"]}}"#
    
    private let appSettings = AppSettings.volatile()
    private let discovery = GifServiceDiscoveryMock()
    private let gua = GifProviderMock()
    private let klipy = GifProviderMock()
    private var providers: GifProviders!
    
    init() {
        StickersHTTPStub.reset()
        appSettings.guaStickersAndGifsEnabled = true
        appSettings.guaGifSearchEnabled = true
        gua.underlyingInfo = GifProviderInfo(id: "gua", name: "Gua", searchPlaceholder: nil, attribution: nil, allowedHosts: [])
        klipy.underlyingInfo = KlipyGifProvider.info
        discovery.providerServerNameReturnValue = .success(gua)
    }
    
    @Test
    func theHomeserversProviderComesFirst() async throws {
        makeProviders()
        try await waitUntil { !self.ids.isEmpty }
        
        #expect(ids == ["gua", "klipy"])
        #expect(discovery.providerServerNameReceivedInvocations == ["example.org"])
    }
    
    @Test
    func eitherProviderCanBeMissing() async throws {
        discovery.providerServerNameReturnValue = .success(nil)
        makeProviders()
        try await waitUntil { self.ids == ["klipy"] }
        
        discovery.providerServerNameReturnValue = .success(gua)
        makeProviders(hasBuiltInProvider: false)
        try await waitUntil { self.ids == ["gua"] }
        
        discovery.providerServerNameReturnValue = .success(nil)
        makeProviders(hasBuiltInProvider: false)
        try await waitUntil { self.discovery.providerServerNameCallsCount == 3 }
        #expect(ids.isEmpty)
    }
    
    @Test
    func withoutAServerNameNothingIsRead() async throws {
        makeProviders(serverName: nil)
        try await waitUntil { self.ids == ["klipy"] }
        
        #expect(!discovery.providerServerNameCalled)
    }
    
    @Test
    func noProviderIsOfferedBeforeTheHomeserverAnswers() async throws {
        discovery.providerServerNameClosure = { [gua] _ in
            try? await Task.sleep(for: .milliseconds(100))
            return .success(gua)
        }
        var lists: [[String]] = []
        makeProviders()
        let cancellable = providers.providersPublisher.sink { lists.append($0.map(\.id)) }
        defer { cancellable.cancel() }
        
        try await waitUntil { self.ids.count == 2 }
        #expect(lists == [[], ["gua", "klipy"]])
    }
    
    @Test
    func theListFollowsTheSetting() async throws {
        appSettings.guaGifSearchEnabled = false
        makeProviders()
        try await Task.sleep(for: .milliseconds(50))
        #expect(ids.isEmpty)
        #expect(!discovery.providerServerNameCalled)
        
        appSettings.guaGifSearchEnabled = true
        try await waitUntil { self.ids == ["gua", "klipy"] }
        
        appSettings.guaGifSearchEnabled = false
        try await waitUntil { self.ids.isEmpty }
        
        appSettings.guaGifSearchEnabled = true
        try await waitUntil { self.ids == ["gua", "klipy"] }
        #expect(discovery.providerServerNameCallsCount == 2)
    }
    
    @Test
    func anAnswerThatArrivesAfterSwitchingOffIsDropped() async throws {
        discovery.providerServerNameClosure = { [gua] _ in
            try? await Task.sleep(for: .milliseconds(50))
            return .success(gua)
        }
        makeProviders()
        try await waitUntil { self.discovery.providerServerNameCalled }
        
        appSettings.guaGifSearchEnabled = false
        try await Task.sleep(for: .milliseconds(150))
        
        #expect(ids.isEmpty)
    }
    
    @Test
    func onlyAHomeserverThatGaveNoAnswerIsAskedAgain() async throws {
        discovery.providerServerNameReturnValue = .failure(.network(URLError(.notConnectedToInternet)))
        makeProviders()
        try await waitUntil { self.ids == ["klipy"] }
        
        discovery.providerServerNameReturnValue = .success(gua)
        providers.retryIfNeeded()
        try await waitUntil { self.ids == ["gua", "klipy"] }
        
        providers.retryIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(discovery.providerServerNameCallsCount == 2)
    }
    
    @Test
    func theWellKnownFileOfTheUsersServerIsRead() async throws {
        StickersHTTPStub.respond(path: "/.well-known/matrix/client", body: Self.wellKnown)
        
        let provider = try await makeDiscovery().provider(serverName: "example.org:8448").get()
        
        #expect(provider?.info.name == "Gua")
        let request = try #require(StickersHTTPStub.requests.first)
        #expect(request.url?.absoluteString == "https://example.org:8448/.well-known/matrix/client")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(StickersHTTPStub.requests.count == 1)
    }
    
    @Test
    func onlyALocalTestServerIsReadOverPlainHTTP() async {
        for name in ["localhost:18300", "10.0.2.2:18300", "localhost.example.org", "example.org"] {
            _ = await makeDiscovery().provider(serverName: name)
        }
        
        #expect(StickersHTTPStub.requests.compactMap { $0.url?.scheme } == ["http", "http", "https", "https"])
    }
    
    @Test
    func aServerWithoutAServiceIsNotAFailure() async throws {
        #expect(try await makeDiscovery().provider(serverName: "example.org").get() == nil)
        
        StickersHTTPStub.respond(path: "/.well-known/matrix/client", body: #"{"m.homeserver":{"base_url":"https://matrix.example.org"}}"#)
        #expect(try await makeDiscovery().provider(serverName: "example.org").get() == nil)
        
        StickersHTTPStub.respond(path: "/.well-known/matrix/client", status: 502, body: "")
        guard case .failure(.server(status: 502)) = await makeDiscovery().provider(serverName: "example.org") else {
            Issue.record("Expected the server error")
            return
        }
    }
    
    /// The real list, clients and panel, with only the network replaced.
    @Test
    func withGifSearchOffNothingIsRequested() async throws {
        StickersHTTPStub.respond(path: "/.well-known/matrix/client", body: Self.wellKnown)
        appSettings.guaGifSearchEnabled = false
        appSettings.guaExpressionPanelShowsGifs = true
        let builtInProvider = KlipyGifProvider(configuration: .init(apiKey: "key-123", proxyHost: nil), sessionConfiguration: StickersHTTPStub.sessionConfiguration())
        let viewModel = makePanel(GifProviders(appSettings: appSettings, serverName: { "example.org" }, discovery: makeDiscovery(), builtInProvider: builtInProvider))
        
        viewModel.context.send(viewAction: .setPresentation(.compact))
        viewModel.context.send(viewAction: .selectTab(.gifs))
        viewModel.context.send(viewAction: .updateSearch("cat"))
        viewModel.context.send(viewAction: .selectGifProvider(id: "klipy"))
        viewModel.context.send(viewAction: .selectGifSource(.trending))
        viewModel.context.send(viewAction: .retryGifs)
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(!viewModel.state.showsGifs)
        #expect(StickersHTTPStub.requests.isEmpty)
        
        // The same panel does make requests once GIF search is on.
        appSettings.guaGifSearchEnabled = true
        try await waitUntil { viewModel.state.gifProviders.count == 2 }
        viewModel.context.send(viewAction: .selectTab(.gifs))
        try await waitUntil { viewModel.state.gifContent == .failed }
        #expect(Set(StickersHTTPStub.requests.compactMap { $0.url?.host() }) == ["example.org", "gifs.example.org"])
    }
    
    private var ids: [String] {
        providers.providersPublisher.value.map(\.id)
    }
    
    private func makeProviders(serverName: String? = "example.org", hasBuiltInProvider: Bool = true) {
        providers = GifProviders(appSettings: appSettings,
                                 serverName: { serverName },
                                 discovery: discovery,
                                 builtInProvider: hasBuiltInProvider ? klipy : nil)
    }
    
    private func makeDiscovery() -> GifServiceDiscovery {
        GifServiceDiscovery(language: "en", sessionConfiguration: StickersHTTPStub.sessionConfiguration())
    }
    
    private func makePanel(_ gifProviders: GifProviders) -> ExpressionPanelViewModel {
        let packClient = StickerPackClientMock()
        packClient.packEventsRoomIDReturnValue = .success([])
        let directory = URL.temporaryDirectory.appending(path: "GifProvidersTests-\(UUID().uuidString)")
        return ExpressionPanelViewModel(stickersAndGifs: StickersAndGifs(clientProxy: ClientProxyMock(.init()),
                                                                         appSettings: appSettings,
                                                                         sessionDirectories: SessionDirectories(dataDirectory: directory, cacheDirectory: directory),
                                                                         gifProviders: gifProviders,
                                                                         packClient: packClient),
                                        roomProxy: JoinedRoomProxyMock(.init()),
                                        stickerSender: StickerSenderMock(),
                                        gifSender: GifSenderMock(),
                                        cutoutService: StickerCutoutServiceMock(),
                                        appSettings: appSettings,
                                        threadRootEventID: nil,
                                        latestEventID: { nil },
                                        loadedReplyTarget: { _ in .notLoaded },
                                        mediaProvider: nil,
                                        userIndicatorController: UserIndicatorControllerMock(),
                                        searchDebounce: .milliseconds(10))
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
