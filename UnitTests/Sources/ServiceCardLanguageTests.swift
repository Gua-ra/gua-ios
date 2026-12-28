//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import SwiftUI
import Testing
import UIKit

/// With the phone and the app in English, every text and label from a card approved in Portuguese to the preview of its receipt is
/// Portuguese. What the service sends is Portuguese too, as a service approved in Portuguese sends it.
@MainActor
struct ServiceCardLanguageTests {
    private let portuguese = ServiceLocale("pt-BR")
    private let readAt = Calendar.current.date(bySettingHour: 14, minute: 32, second: 0, of: .now)
    
    init() throws {
        try turnOnAccessibility()
    }
    
    @Test
    func theCardIsDrawnInItsLanguage() async throws {
        try await expectNoEnglish(in: cardCases())
    }
    
    @Test
    func theSignInSheetIsDrawnInTheLanguageOfTheCard() async throws {
        try await expectNoEnglish(in: sheetCases())
    }
    
    @Test
    func theChoiceOfWhatToPayIsDrawnInTheLanguageOfTheCard() async throws {
        try await expectNoEnglish(in: paymentChoiceCases())
    }
    
    @Test
    func thePaymentCodeIsDrawnInTheLanguageOfTheCard() async throws {
        try await expectNoEnglish(in: paymentCodeCases())
    }
    
    @Test
    func theChoiceBetweenTheAppsOfABankIsDrawnInTheLanguageOfTheCard() async throws {
        let sheet = try portugueseSheet()
        let ownCode = code(minor: 159_000)
        let window = try host(payment(.pay, sheet: sheet) { state in
            state.selectedOption = Self.childTickets
            state.details = .init(ownCode)
            state.code = ownCode.code
            state.bindings.appToChoose = sheet.apps[0]
        })
        defer { window.isHidden = true }
        
        var report = try DrawnLanguageReport()
        try await report.add("bank choice", settledTexts(in: window, isPresenting: true))
        report.recordEnglish()
    }
    
    /// A receipt reaches its preview with the language of its card, as the card's sheet starts it.
    @Test
    func theReceiptIsDrawnInTheLanguageOfTheCard() async throws {
        let preview = receiptPreview(maxUploadSize: nil)
        let window = try host(ElementNavigationStack { MediaUploadPreviewScreen(context: preview.context) }.serviceLocale(portuguese))
        defer { window.isHidden = true }
        
        var report = try DrawnLanguageReport()
        try await report.add("receipt preview", settledTexts(in: window))
        // The screen opens the warning from its info button, inside its own environment.
        preview.context.isPresentingMediaCaptionWarning = true
        try await report.add("receipt preview, caption warning", settledTexts(in: window, isPresenting: true))
        report.recordEnglish()
    }
    
    @Test
    func theAlertForAReceiptThatIsTooLargeIsDrawnInTheLanguageOfTheCard() async throws {
        let preview = receiptPreview(maxUploadSize: 100)
        let window = try host(ElementNavigationStack { MediaUploadPreviewScreen(context: preview.context) }.serviceLocale(portuguese))
        defer { window.isHidden = true }
        _ = try await settledTexts(in: window)
        preview.context.send(viewAction: .send)
        
        var report = try DrawnLanguageReport()
        try await report.add("receipt preview, file too large", settledTexts(in: window, isPresenting: true))
        report.recordEnglish()
    }
    
    /// The receipt menu only lists its sources once opened, and toasts come and go, so their texts are taken as the card's language gives them.
    @Test
    func theTextsShownLaterAreInTheLanguageOfTheCard() throws {
        let strings = ServiceCardStrings(locale: portuguese)
        var report = try DrawnLanguageReport()
        try report.add("texts of the receipt menu, a toast or an alert", ServiceCardStrings.Key.allCases.map { key in
            key.takesTwoNumbers ? strings(key, 1, 2) : strings(key, "Ateliê")
        })
        report.recordEnglish()
    }
    
    // MARK: - The card in the timeline
    
    private struct CardCase {
        let name: String
        let content: ServiceCardContent
        let status: ServiceCardStatus
        let payAction: ServiceCardPayAction
    }
    
    private func cardCases() throws -> [(String, AnyView)] {
        let toPay = course(status: .init(tone: .neutral, text: "A pagar", icon: nil))
        let paid = course(status: .init(tone: .positive, text: "Tudo pago", icon: .check), note: "Não precisa pagar de novo.")
        let cases = [
            CardCase(name: "not connected", content: toPay, status: .notConnected, payAction: .connect),
            CardCase(name: "connected today", content: partlyPaid, status: .connected(asOf: readAt, hasFailed: false), payAction: .paymentSheet),
            CardCase(name: "update failed", content: partlyPaid, status: .connected(asOf: readAt, hasFailed: true), payAction: .paymentSheet),
            CardCase(name: "own page", content: partlyPaid, status: .connected(asOf: readAt, hasFailed: false), payAction: .openURL),
            CardCase(name: "without current values", content: toPay, status: .connected(asOf: nil, hasFailed: false), payAction: .paymentSheet),
            CardCase(name: "paid", content: paid, status: .connected(asOf: readAt, hasFailed: false), payAction: .hidden),
            CardCase(name: "unavailable", content: toPay, status: .unavailable, payAction: .hidden),
            CardCase(name: "confirmation", content: confirmation, status: .fixed, payAction: .hidden)
        ]
        let viewModel = TimelineViewModel.mock(timelineKind: .live)
        let presentations = Dictionary(uniqueKeysWithValues: cases.enumerated().map { index, card in
            ("case-\(index)", ServiceCardPresentation(content: card.content, status: card.status, isRefreshing: false, payAction: card.payAction))
        })
        // Every card here has its own presentation; the fallback only satisfies the type.
        let fallback = ServiceCardPresentation(content: toPay, status: .fixed, isRefreshing: false, payAction: .hidden)
        viewModel.state.serviceCardPresentationProvider = { message in message.card.ref.flatMap { presentations[$0] } ?? fallback }
        return cases.enumerated().map { index, card in
            let item = timelineItem(ref: "case-\(index)", content: card.content, isConfirmation: card.status == .fixed)
            let view = cardStack(item)
                .environmentObject(viewModel.context)
                .environment(\.timelineContext, viewModel.context)
            return (card.name, AnyView(view))
        } + [("updating", AnyView(refreshingCard()))]
    }
    
    private func refreshingCard() -> some View {
        let refreshing = TimelineViewModel.mock(timelineKind: .live)
        let presentation = ServiceCardPresentation(content: partlyPaid, status: .connected(asOf: readAt, hasFailed: false), isRefreshing: true, payAction: .paymentSheet)
        refreshing.state.serviceCardPresentationProvider = { _ in presentation }
        return cardStack(timelineItem(ref: "refreshing", content: partlyPaid, isConfirmation: false))
            .environmentObject(refreshing.context)
            .environment(\.timelineContext, refreshing.context)
    }
    
    /// The card as the bubble draws it. The bubble's time, sender name and message menu follow the phone's language, like the rest of the chat.
    private func cardStack(_ item: TextRoomTimelineItem) -> some View {
        item.content.serviceCard.map { message in
            ServiceCardStack(message: message, actions: item.content.actions, sentAt: item.timestamp) {
                if item.content.hasBubbleBody, let text = item.content.bubbleFormattedBody {
                    FormattedBodyText(attributedString: text.limitingFonts(to: .serviceCardMaximum))
                }
            }
        }
    }
    
    private func timelineItem(ref: String, content: ServiceCardContent, isConfirmation: Bool) -> TextRoomTimelineItem {
        var itemContent = TextRoomTimelineItemContent(body: "", formattedBody: isConfirmation ? AttributedString("Oi, Sam, registrei o pagamento que você enviou.") : nil)
        let pay = "https://craft.example.org/pottery/pay"
        itemContent.actions = [("Pagar", pay), ("Ver aula", "https://craft.example.org/pottery")].compactMap { label, address in
            guard !isConfirmation || address != pay, let url = URL(string: address) else { return nil }
            return GuaMessageAction(label: label, rawURL: address, url: url)
        }
        let card = ServiceCard(service: "https://craft.example.org",
                               ref: ref,
                               replacement: isConfirmation ? .quote(precedingHTML: "") : .body,
                               eyebrow: isConfirmation ? nil : .init(icon: .bell, text: "Do ateliê"),
                               content: content,
                               pay: isConfirmation ? nil : pay)
        itemContent.serviceCard = ServiceCardMessage(source: .init(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!craft:example.org"),
                                                     card: card,
                                                     locale: portuguese,
                                                     senderDisplayName: "Ateliê")
        return TextRoomTimelineItem(id: .randomEvent,
                                    timestamp: .mock,
                                    isOutgoing: false,
                                    isEditable: false,
                                    canBeRepliedTo: true,
                                    sender: .init(id: "@craft:example.org", displayName: "Ateliê"),
                                    content: itemContent)
    }
    
    private var partlyPaid: ServiceCardContent {
        course(value: .init(label: "Falta pagar · Adultos e crianças", prefix: "R$", text: "2.800,00", detail: "de R$ 4.350,00 ao todo"),
               status: .init(tone: .progress, text: "Sinal pago", icon: nil),
               progress: 36,
               rows: [row("Adultos", "R$ 1.210,00", detail: "de R$ 2.760,00"), row("Crianças", "R$ 1.590,00")],
               note: "Ainda falta conferir um comprovante.")
    }
    
    private var confirmation: ServiceCardContent {
        ServiceCardContent(title: "Aula de cerâmica · Adultos e crianças",
                           caption: nil,
                           value: nil,
                           status: .init(tone: .positive, text: "Tudo pago", icon: .check),
                           progress: nil,
                           progressText: nil,
                           rows: [row("Pago agora", "R$ 2.800,00"), row("Pago no total", "R$ 4.350,00")],
                           note: "Comprovante registrado. Ainda falta conferir.")
    }
    
    private func course(value: ServiceCardContent.Value? = nil,
                        status: ServiceCardContent.Status,
                        progress: Int? = nil,
                        rows: [ServiceCardContent.Row] = [],
                        note: String? = nil) -> ServiceCardContent {
        ServiceCardContent(title: "Aula de cerâmica",
                           caption: "Começa em 15 de março",
                           value: value ?? .init(label: "Total · Adultos e crianças", prefix: "R$", text: "4.350,00", detail: nil),
                           status: status,
                           progress: progress,
                           progressText: progress.map { "\($0)% pago" },
                           rows: rows.isEmpty ? [row("Adultos", "R$ 2.760,00"), row("Crianças", "R$ 1.590,00")] : rows,
                           note: note)
    }
    
    private func row(_ label: String, _ text: String, detail: String? = nil) -> ServiceCardContent.Row {
        ServiceCardContent.Row(label: label, text: text, detail: detail, tone: .neutral, isSeparated: false)
    }
    
    // MARK: - The sign-in sheet
    
    private func sheetCases() -> [(String, AnyView)] {
        let states: [(String, ServiceConnectSheetViewState)] = [
            ("pay", .init(purpose: .pay, host: "craft.example.org", locale: portuguese)),
            ("see values", .init(purpose: .seeValues, host: "craft.example.org", locale: portuguese)),
            ("named, can pay", .init(purpose: .pay, host: "craft.example.org", serviceName: "Ateliê", canPay: true, locale: portuguese)),
            ("signing in", .init(purpose: .pay, host: "craft.example.org", locale: portuguese, isConnecting: true)),
            ("failed", .init(purpose: .pay, host: "craft.example.org", serviceName: "Ateliê", locale: portuguese, hasFailed: true))
        ]
        return states.map { name, state in
            (name, AnyView(ServiceConnectSheet(context: ServiceConnectSheetViewModelType(initialViewState: state).context).serviceLocale(state.locale)))
        }
    }
    
    // MARK: - The payment sheet
    
    /// A step that shows a code, and what else differs from the plain one.
    private struct CodeCase {
        let name: String
        let step: ServicePaymentScreenViewState.Step
        let code: ServicePaymentCode
        var change: (inout ServicePaymentScreenViewState) -> Void = { _ in }
    }
    
    private func paymentChoiceCases() throws -> [(String, AnyView)] {
        let sheet = try portugueseSheet()
        return [
            ("loading without texts", payment(.loading, sheet: nil)),
            ("unavailable without texts", payment(.unavailable, sheet: nil)),
            ("unavailable", payment(.unavailable, sheet: sheet)),
            ("choose", payment(.choose, sheet: sheet)),
            ("choose with notices", payment(.choose, sheet: sheet) { state in
                state.payment = offer(notice: .init(icon: .check, text: "Seus ingressos ficam reservados até amanhã."),
                                      warning: .init(text: "Você gerou um código para estes ingressos hoje às 14:05. Se pagou, envie o comprovante antes de gerar outro.",
                                                     action: "Já paguei, enviar comprovante"),
                                      payFirst: .init(ref: "drawing", text: "A aula de desenho lota primeiro. Pague essa antes desta.",
                                                      action: "Abrir aula de desenho"))
                state.changeMessage = "Os valores mudaram enquanto você escolhia. Confira de novo."
            }),
            ("amount", payment(.amount, sheet: sheet) { $0.selectedOption = Self.typed; $0.bindings.amount = "1.000,00" }),
            ("amount too high", payment(.amount, sheet: sheet) { $0.selectedOption = Self.typed; $0.bindings.amount = "4.000,00" }),
            ("pay, code coming", payment(.pay, sheet: sheet) { $0.selectedOption = Self.childTickets }),
            ("settled", payment(.settled, sheet: sheet) { $0.payment = offer(state: .paid, message: "Nada a pagar", detail: "Todos os ingressos estão pagos.") })
        ]
    }
    
    private func paymentCodeCases() throws -> [(String, AnyView)] {
        let sheet = try portugueseSheet()
        let ownCode = code(minor: 159_000)
        let partCode = code(minor: 100_000, open: 159_000)
        let codeCases = [
            CodeCase(name: "pay", step: .pay, code: ownCode),
            CodeCase(name: "copied", step: .pay, code: ownCode) { $0.copyState = .copied; $0.lastUsedAppID = "app2" },
            CodeCase(name: "copy first", step: .pay, code: ownCode) { $0.isCopyFirstShown = true },
            CodeCase(name: "amount changed", step: .pay, code: partCode) { $0.amountNotice = .changed(earlierMinor: 159_000) },
            CodeCase(name: "another amount chosen", step: .pay, code: ownCode) { $0.amountNotice = .selectedOther },
            CodeCase(name: "copy failed", step: .pay, code: ownCode) { $0.copyState = .failed; $0.isCodeShown = true; $0.isCodeRevealed = true },
            CodeCase(name: "bank did not open", step: .pay, code: ownCode) { state in
                state.copyState = .copied
                state.chosenTargetIDs = ["app1": "app1b"]
                state.failedLaunch = .init(app: sheet.apps[1], target: sheet.apps[1].targets[0])
            },
            CodeCase(name: "QR code", step: .qrCode, code: ownCode),
            CodeCase(name: "part of the balance", step: .pay, code: partCode) { $0.selectedOption = Self.typed; $0.bindings.amount = "1.000,00" },
            CodeCase(name: "returned", step: .returned, code: partCode),
            CodeCase(name: "returned, checked by hand", step: .returned, code: code(minor: 276_000, note: "O comprovante será conferido à mão.")),
            CodeCase(name: "expired", step: .expired, code: partCode)
        ]
        return codeCases.map { codeCase in
            (codeCase.name, payment(codeCase.step, sheet: sheet) { state in
                state.selectedOption = Self.childTickets
                state.details = .init(codeCase.code)
                state.code = codeCase.step == .expired ? nil : codeCase.code.code
                codeCase.change(&state)
            })
        }
    }
    
    private func payment(_ step: ServicePaymentScreenViewState.Step,
                         sheet: ServicePaymentSheet?,
                         _ change: (inout ServicePaymentScreenViewState) -> Void = { _ in }) -> AnyView {
        var state = ServicePaymentScreenViewState(cardTitle: "Aula de cerâmica", canSendReceipt: true)
        state.locale = portuguese
        state.step = step
        state.sheet = sheet
        state.payment = offer()
        state.readAt = readAt
        change(&state)
        return AnyView(ServicePaymentScreen(context: ServicePaymentScreenViewModelType(initialViewState: state).context).serviceLocale(portuguese))
    }
    
    private func offer(state: ServicePayment.State = .open,
                       message: String? = nil,
                       detail: String? = nil,
                       notice: ServicePayment.Notice? = nil,
                       warning: ServicePayment.Warning? = nil,
                       payFirst: ServicePayment.CardToPayFirst? = nil) -> ServicePayment {
        ServicePayment(state: state,
                       title: "Aula de cerâmica",
                       message: message,
                       detail: detail,
                       notice: notice,
                       warning: warning,
                       options: state == .open ? [Self.childTickets, Self.adultTickets, Self.everything, Self.typed] : [],
                       payFirst: payFirst)
    }
    
    private func code(minor: Int64, open: Int64? = nil, note: String? = nil) -> ServicePaymentCode {
        ServicePaymentCode(code: ServiceSecret("EXEMPLO-0000-1111-2222-3333-4444-5555-6666-7777-8888-\(minor)"),
                           minor: minor,
                           payee: .init(name: "Ateliê Exemplo", bank: "Banco Exemplo"),
                           reference: "Aula de cerâmica · crianças",
                           balance: open.map { .init(open: $0, after: $0 - minor) },
                           showFor: 900,
                           note: note)
    }
    
    private static let childTickets = ServicePayment.Option(id: "child", label: "Ingressos de crianças", detail: "De 6 a 12 anos", note: nil, amount: .fixed(159_000))
    private static let adultTickets = ServicePayment.Option(id: "adults", label: "Ingressos de adultos", detail: nil, note: "O comprovante será conferido à mão.", amount: .fixed(276_000))
    private static let everything = ServicePayment.Option(id: "all", label: "Todos os ingressos", detail: "Adultos e crianças", note: nil, amount: .fixed(435_000))
    private static let typed = ServicePayment.Option(id: "other", label: "Outro valor", detail: "Você escolhe quanto pagar agora", note: nil, amount: .typed(1...159_000))
    
    /// A sheet as a service approved in Portuguese sends it.
    private func portugueseSheet() throws -> ServicePaymentSheet {
        let json = """
        {
            "v": 1, "locale": "pt-BR", "currency": "BRL",
            "texts": {
                "title": "Pagar", "choose": "O que você quer pagar?", "choose_loading": "Consultando os valores…",
                "updated": "Atualizado hoje às {time}.",
                "amount_title": "Quanto você quer pagar agora?", "amount_title_short": "Valor",
                "amount_hint": "Digite um valor de até {max}.", "amount_too_high": "É valor demais. Digite até {max}.",
                "continue": "Continuar", "pay_label": "Valor a pagar", "payee_label": "Recebedor",
                "balance_label": "Saldo atual", "after_label": "Saldo depois do pagamento",
                "after_note": "Este saldo só vale depois que o pagamento for feito e registrado.",
                "step_copy": "Copie o código", "copy": "Copiar código", "copying": "Gerando o código…", "copied": "Código copiado",
                "copy_again": "Copiar de novo", "copy_failed": "Não deu para copiar. Tente de novo.",
                "show_code": "Mostrar o código", "hide_code": "Ocultar o código", "hold_to_copy": "Toque e segure o código para copiar.",
                "changed": "O valor mudou. Copie o código novo e não use o anterior, de {amount}.",
                "selected_other": "Você escolheu outro valor. Copie o código novo antes de abrir o banco.",
                "copy_first": "Copie o código antes de abrir o banco.",
                "step_open": "Abra o app do seu banco", "paste": "Escolha pagar com código e cole.",
                "paste_after_manual_copy": "Depois de copiar o código, abra o banco e cole.",
                "check": "Confira o recebedor e o valor antes de confirmar.",
                "after": "Depois de pagar, salve o comprovante no banco e volte para enviá-lo.",
                "last_opened": "Aberto da última vez", "store_ios": "Ver na App Store", "store_android": "Ver na loja",
                "store_hint_ios": "Banco Exemplo e Banco Quatro: toque em Abrir na App Store.",
                "other_device": "Pagar com outro aparelho", "other_device_detail": "Leia o QR code com o outro celular",
                "scan": "Abra o app do banco no outro aparelho e leia o QR code.",
                "return_title": "Você pagou?", "return_bar": "Comprovante", "return_amount_label": "Valor do código",
                "return_text": "Envie neste chat o comprovante que você salvou no banco. O saldo só muda depois que ele for registrado.",
                "return_text_manual": "Envie neste chat o comprovante que você salvou no banco. Ele será conferido à mão.",
                "send_receipt": "Enviar comprovante", "not_paid": "Ainda não paguei",
                "expired": "Passaram 15 minutos e o código não aparece mais. Se pagou, envie o comprovante. Se não, gere um código novo e não use o anterior.",
                "new_code": "Gerar código novo",
                "unavailable_title": "Não deu para consultar o valor atual",
                "unavailable_text": "O serviço não respondeu e nenhum código foi gerado. Tente de novo daqui a alguns minutos.",
                "retry": "Tentar de novo", "open_portal": "Ver aula", "back": "Voltar", "close": "Fechar", "cancel": "Cancelar"
            },
            "apps": [
                { "id": "app1", "name": "Banco Exemplo", "failed_ios": "Não deu para abrir o Banco Exemplo. Procure o app na tela de início.",
                  "choose": { "title": "Qual app do Banco Exemplo você usa?", "message_ios": "A página dele abre na App Store.", "switch": "Usar o outro app do Banco Exemplo" },
                  "targets": [ { "id": "app1a", "name": "Banco Exemplo", "detail": "Para pessoas", "ios_links": [], "app_store": "123456789" },
                               { "id": "app1b", "name": "Banco Exemplo Empresas", "detail": "Para empresas", "ios_links": [], "app_store": "123456780" } ] },
                { "id": "app2", "name": "Banco Dois", "background": "#1F4E3D", "failed_ios": "Não deu para abrir o Banco Dois. Procure o app na tela de início.",
                  "targets": [ { "id": "app2a", "name": "Banco Dois", "ios_links": ["https://other.example.org/open/"], "app_store": "123456781" } ] },
                { "id": "app3", "name": "Banco Três", "background": "#5B3A8C", "failed_ios": "Não deu para abrir o Banco Três. Procure o app na tela de início.",
                  "targets": [ { "id": "app3a", "name": "Banco Três", "ios_links": ["https://sample.example.org/open/"], "app_store": "123456782" } ] },
                { "id": "app4", "name": "Banco Quatro", "failed_ios": "Não deu para abrir o Banco Quatro. Procure o app na tela de início.",
                  "targets": [ { "id": "app4a", "name": "Banco Quatro", "ios_links": [], "app_store": "123456783" } ] }
            ]
        }
        """
        return try ServicePaymentSheet(ServiceCardObject(data: Data(json.utf8)))
    }
    
    // MARK: - The receipt
    
    private func receiptPreview(maxUploadSize: UInt?) -> MediaUploadPreviewScreenViewModel {
        let clientProxy = ClientProxyMock(.init())
        if let maxUploadSize {
            clientProxy.underlyingMaxMediaUploadSize = .success(maxUploadSize)
        }
        let imageURL = Bundle(for: TestBundleMarker.self).url(forResource: "test_animated_image.gif", withExtension: nil) ?? .picturesDirectory
        return MediaUploadPreviewScreenViewModel(mediaURLs: [imageURL],
                                                 caption: nil,
                                                 title: "comprovante.gif",
                                                 shouldShowCaptionWarning: true,
                                                 galleryEnabled: true,
                                                 mediaUploadingPreprocessor: MediaUploadingPreprocessor(userSettings: .mock()),
                                                 timelineController: TimelineControllerMock(.init()),
                                                 clientProxy: clientProxy,
                                                 userIndicatorController: UserIndicatorControllerMock(),
                                                 strings: ServiceCardStrings(locale: portuguese))
    }
    
    // MARK: - Drawing
    
    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        // Tall enough that nothing of a sheet waits for a scroll.
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 3000)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
    
    private func expectNoEnglish(in cases: [(String, AnyView)]) async throws {
        var report = try DrawnLanguageReport()
        for (name, view) in cases {
            let window = try host(view)
            defer { window.isHidden = true }
            try await report.add(name, settledTexts(in: window))
        }
        report.recordEnglish()
    }
    
    /// The texts once two reads in a row agree. While `isPresenting`, only once the sheet, popover or alert has finished appearing.
    private func settledTexts(in window: UIWindow, isPresenting: Bool = false) async throws -> [String] {
        var previous: [String]?
        var isPresented = false
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            window.layoutIfNeeded()
            isPresented = window.rootViewController?.presentedViewController?.isBeingPresented == false
            let texts = drawnTexts(in: window)
            if !texts.isEmpty, texts == previous, isPresented || !isPresenting {
                return texts
            }
            previous = texts
        }
        try #require(isPresented || !isPresenting, "Nothing appeared over the screen")
        return previous ?? []
    }
    
    /// The labels, values, hints and action names of everything on screen.
    private func drawnTexts(in window: UIWindow) -> [String] {
        window.accessibilityObjects.flatMap { object in
            var texts = [object.accessibilityLabel, object.accessibilityValue, object.accessibilityHint].compactMap(\.self)
            texts += (object.accessibilityCustomActions ?? []).map(\.name)
            if let label = object as? UILabel, let text = label.text {
                texts.append(text)
            }
            if let field = object as? UITextField {
                texts += [field.text, field.placeholder].compactMap(\.self)
            }
            return texts
        }
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

private final class TestBundleMarker { }

/// Finds what was left in English on a screen that should be in another language, by the app's own string tables. A text the app has in
/// English and differently or not at all in the language, an English month or weekday, a 12-hour time or an amount written the English way is English.
private struct AppLanguageCheck {
    private let englishTexts: Set<String>
    private let englishTemplates: [(text: String, regex: NSRegularExpression)]
    private let englishPhrases: [String]
    
    private static let format = regex(#"%(\d+\$)?[-#+0]*\d*(\.\d+)?(ll|l|h|q|z|t|j)?[@dDiuUxXoOfFeEgGcCsSaAp]|%%"#)
    // Jan, Mar, Jun, Jul and Nov are left out, as Portuguese abbreviates those months the same way.
    private static let englishDate = regex(#"\b(January|February|March|April|May|June|July|August|September|October|November|December|"# +
        #"Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|Feb|Apr|Aug|Sept?|Oct|Dec|Mon|Tue|Wed|Thu|Fri|Sat|Sun)\b|\d[\s\u00A0\u202F]?[AP]M\b"#)
    // A comma between thousands, or a point before cents, as in 1,234.50.
    private static let englishAmount = regex(#"\d,\d{3}(?!\d)|\d\.\d{2}(?![\d.])"#)
    
    init(language: String) throws {
        let english = Self.tables(for: "en")
        let translated = Self.tables(for: language)
        try #require(!english.isEmpty && !translated.isEmpty, "No string tables in the app bundle")
        // A text that is also one of the translations is correct in the language too, such as a name or a borrowed word.
        let translatedValues = Set(translated.values.joined())
        // A key the language lacks falls back to English.
        let englishOnly = Set(english.flatMap { key, values in
            values.filter { value in translated[key].map { !$0.contains(value) } ?? true }
        }).filter { !translatedValues.contains($0) && Self.letterCount(in: $0) >= 2 }
        let templates = englishOnly.filter { Self.format.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        let texts = englishOnly.subtracting(templates)
        englishTexts = texts
        englishTemplates = templates.map { ($0, Self.templateRegex($0)) }
        englishPhrases = texts.filter { $0.split(separator: " ").count >= 3 }
    }
    
    /// Why `text` is English, or nil when it is not.
    func englishIn(_ text: String) -> String? {
        let parts = [text] + text.split(separator: "\n").map(String.init).filter { $0 != text }
        if let part = parts.first(where: englishTexts.contains) {
            return "the app's English text \"\(part)\""
        }
        for part in parts {
            if let template = englishTemplates.first(where: { $0.regex.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) != nil }) {
                return "the app's English text \"\(template.text)\""
            }
        }
        if let phrase = englishPhrases.first(where: { Self.containsWords(text, $0) }) {
            return "contains the app's English text \"\(phrase)\""
        }
        let range = NSRange(text.startIndex..., in: text)
        if let match = Self.englishDate.firstMatch(in: text, range: range), let found = Range(match.range, in: text) {
            return "an English date or time, \"\(text[found])\""
        }
        if let match = Self.englishAmount.firstMatch(in: text, range: range), let found = Range(match.range, in: text) {
            return "an amount written the English way, \"\(text[found])\""
        }
        return nil
    }
    
    /// Every text of the string tables of `language` by key, the variants of plurals included. InfoPlist only holds the system's prompts.
    private static func tables(for language: String) -> [String: Set<String>] {
        var tables: [String: Set<String>] = [:]
        for type in ["strings", "stringsdict"] {
            for path in Bundle.app.paths(forResourcesOfType: type, inDirectory: nil, forLocalization: language) where !path.hasSuffix("InfoPlist.strings") {
                guard let table = NSDictionary(contentsOfFile: path) as? [String: Any] else { continue }
                for (key, value) in table {
                    tables[key, default: []].formUnion(texts(in: value))
                }
            }
        }
        return tables
    }
    
    private static func texts(in value: Any) -> [String] {
        switch value {
        case let text as String: [text]
        case let table as [String: Any]: table.filter { !$0.key.hasPrefix("NSString") }.flatMap { texts(in: $0.value) }
        default: []
        }
    }
    
    private static func letterCount(in text: String) -> Int {
        format.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "").filter(\.isLetter).count
    }
    
    private static func templateRegex(_ template: String) -> NSRegularExpression {
        var pattern = "^"
        var start = template.startIndex
        for match in format.matches(in: template, range: NSRange(template.startIndex..., in: template)) {
            guard let range = Range(match.range, in: template) else { continue }
            pattern += NSRegularExpression.escapedPattern(for: String(template[start..<range.lowerBound]))
            pattern += template[range] == "%%" ? "%" : "(.+?)"
            start = range.upperBound
        }
        pattern += NSRegularExpression.escapedPattern(for: String(template[start...])) + "$"
        return regex(pattern, options: .dotMatchesLineSeparators)
    }
    
    private static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            fatalError("Invalid pattern \(pattern): \(error)")
        }
    }
    
    private static func containsWords(_ text: String, _ phrase: String) -> Bool {
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: phrase, range: searchRange) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            if before?.isLetter != true, after?.isLetter != true {
                return true
            }
            searchRange = found.upperBound..<text.endIndex
        }
        return false
    }
}

/// What a test drew in each of its cases, recording one issue at the end with every English text in every case.
private struct DrawnLanguageReport {
    private let check: AppLanguageCheck
    private var findings: [String] = []
    private var counts: [String] = []
    
    init() throws {
        check = try AppLanguageCheck(language: "pt-BR")
    }
    
    mutating func add(_ name: String, _ texts: [String]) throws {
        try #require(!texts.isEmpty, "\(name): nothing was drawn")
        counts.append("\(name): \(texts.count)")
        for text in Set(texts).sorted() {
            if let reason = check.englishIn(text) {
                findings.append("\(name): \"\(text)\" is \(reason)")
            }
        }
    }
    
    func recordEnglish() {
        #expect(!counts.isEmpty, "No case was drawn")
        if !findings.isEmpty {
            Issue.record(Comment(rawValue: "\(findings.count) English texts:\n" + findings.joined(separator: "\n") +
                    "\n\nTexts drawn per case:\n" + counts.joined(separator: "\n")))
        }
    }
}
