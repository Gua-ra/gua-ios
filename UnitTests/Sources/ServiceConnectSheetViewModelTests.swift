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

struct ServiceConnectSheetViewModelTests {
    private let presenter = ServiceConnectPresenterMock()
    private let actions = Actions()
    private let viewModel: ServiceConnectSheetViewModel
    
    init() {
        let source = ServiceCardSource(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org")
        let approvals = ServiceCardApprovedList(ServiceCardApprovedList.hash(senderID: source.senderID, service: source.service, roomID: source.roomID))
        presenter.presentReturnValue = .failure(.failed)
        
        viewModel = ServiceConnectSheetViewModel(source: source, purpose: .pay, serviceCards: .mock(approvals: approvals), presenter: presenter)
        viewModel.actionsPublisher
            .sink { [actions] in actions.received.append($0) }
            .store(in: &actions.cancellables)
    }
    
    @Test
    func aFailedSignInCanBeRepeated() async throws {
        viewModel.context.send(viewAction: .signIn)
        try await eventually { viewModel.state.hasFailed }
        #expect(!viewModel.state.isConnecting)
        
        viewModel.context.send(viewAction: .signIn)
        try await eventually { presenter.presentCallsCount == 2 }
        #expect(actions.received.isEmpty)
    }
    
    @Test
    func aCancelledSignInIsNoFailure() async throws {
        presenter.presentReturnValue = .failure(.cancelled)
        viewModel.context.send(viewAction: .signIn)
        try await eventually { presenter.presentCalled && !viewModel.state.isConnecting }
        #expect(!viewModel.state.hasFailed)
        #expect(actions.received.isEmpty)
    }
    
    @Test
    func aSecondTapStartsNoSecondSignIn() async throws {
        viewModel.context.send(viewAction: .signIn)
        viewModel.context.send(viewAction: .signIn)
        try await eventually { viewModel.state.hasFailed }
        #expect(presenter.presentCallsCount == 1)
    }
    
    @Test
    func theOtherButtons() {
        viewModel.context.send(viewAction: .openPortal)
        viewModel.context.send(viewAction: .cancel)
        #expect(actions.received == [.openPortal, .dismiss])
        #expect(!presenter.presentCalled)
    }
    
    @Test(arguments: [("Craft", "Craft"), ("  Craft  ", "Craft"), (nil, nil), ("", nil), ("   ", nil), ("@craft:example.org", nil),
                      ("https://craft.example.org", nil), ("Craft 123456789012", nil), ("Cra\u{200B}ft", nil), (String(repeating: "B", count: 41), nil)])
    func theTitleNamesTheServiceOnlyWithAUsableName(displayName: String?, expected: String?) {
        #expect(makeViewModel(senderDisplayName: displayName).state.serviceName == expected)
    }
    
    @Test
    func theSheetKeepsTheCardsLanguageAndWhetherItPays() {
        let viewModel = makeViewModel(canPay: true, locale: ServiceLocale("pt-BR"))
        #expect(viewModel.state.canPay)
        #expect(viewModel.state.locale == ServiceLocale("pt-BR"))
        #expect(makeViewModel().state.locale == nil)
    }
    
    @Test
    func theTextsInTheCardsLanguage() {
        let strings = ServiceCardStrings(locale: ServiceLocale("pt-BR"))
        #expect(strings(.connectTitleNamed, "Craft") == "Conectar ao Craft")
        #expect(strings[.connectMessagePay] == "Entre para consultar seu saldo atualizado e pagar diretamente pelo Gua.")
        #expect(strings[.signIn] == "Entrar")
        #expect(strings[.openPortal] == "Abrir portal")
        #expect(strings[.notNow] == "Agora não")
        #expect(ServiceCardStrings(locale: ServiceLocale("fr"))(.connectTitleNamed, "Craft") == "Se connecter à Craft")
    }
    
    /// Every text of a card, in every language the app ships, is translated and keeps its placeholder.
    @Test(arguments: ["en", "pt-BR", "es", "fr"])
    func everyTextHasATranslation(language: String) throws {
        let locale = try #require(ServiceLocale(language))
        let strings = ServiceCardStrings(locale: locale)
        let english = ServiceCardStrings(locale: ServiceLocale("en"))
        for key in ServiceCardStrings.Key.allCases {
            let text = key.takesTwoNumbers ? strings(key, 7, 9) : strings(key, "⟨x⟩")
            let englishText = key.takesTwoNumbers ? english(key, 7, 9) : english(key, "⟨x⟩")
            #expect(text != key.rawValue, "\(key) in \(language)")
            #expect(!text.isEmpty, "\(key) in \(language)")
            #expect(!text.contains("%"), "\(key) in \(language)")
            for placeholder in key.takesTwoNumbers ? ["7", "9"] : ["⟨x⟩"] {
                #expect(englishText.contains(placeholder) == text.contains(placeholder), "\(key) in \(language)")
            }
            if language != "en", !Self.sameAsEnglish.contains([key.rawValue, language]) {
                #expect(text != englishText, "\(key) in \(language) is still English")
            }
        }
    }
    
    // MARK: - Private
    
    /// The only translations that are the English word itself.
    private static let sameAsEnglish: Set<[String]> = [["action_ok", "pt-BR"], ["action_ok", "es"], ["action_ok", "fr"], ["a11y_info", "fr"]]
    
    private final class Actions {
        var received: [ServiceConnectSheetViewModelAction] = []
        var cancellables: Set<AnyCancellable> = []
    }
    
    private func makeViewModel(senderDisplayName: String? = nil, canPay: Bool = false, locale: ServiceLocale? = nil) -> ServiceConnectSheetViewModel {
        let source = ServiceCardSource(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org")
        return ServiceConnectSheetViewModel(source: source, purpose: .pay, senderDisplayName: senderDisplayName, canPay: canPay, locale: locale,
                                            serviceCards: .mock(approvals: ServiceCardApprovedList(nil)), presenter: presenter)
    }
    
    private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 where !condition() {
            await Task.yield()
        }
        try #require(condition(), sourceLocation: sourceLocation)
    }
}
