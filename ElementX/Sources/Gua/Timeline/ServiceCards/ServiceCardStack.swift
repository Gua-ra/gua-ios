//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// A message with a service card: what the card leaves of the message, the card, and the message's own buttons.
struct ServiceCardStack<MessageBody: View>: View {
    /// Keeps rows readable on wide screens, where a label would stand far from its amount.
    private static var maxWidth: CGFloat {
        400
    }
    
    @Environment(\.timelineContext) private var context
    @Environment(\.openURL) private var openURL
    
    let message: ServiceCardMessage
    let actions: [GuaMessageAction]
    let sentAt: Date
    @ViewBuilder let messageBody: MessageBody
    
    private var presentation: ServiceCardPresentation {
        // Without a timeline there is nothing to ask, and every button still opens its address.
        context?.viewState.serviceCardPresentationProvider?(message) ?? ServiceCardPresentation(content: message.card.content,
                                                                                                status: .fixed,
                                                                                                isRefreshing: false,
                                                                                                payAction: message.card.pay == nil ? .hidden : .openURL)
    }
    
    private var links: ServiceCardLinks {
        ServiceCardLinks(pay: actions.first(where: isPayAction)?.url,
                         details: actions.first { !isPayAction($0) }?.url)
    }
    
    var body: some View {
        let presentation = presentation
        
        VStack(alignment: .leading, spacing: 8) {
            messageBody
            ServiceCardView(card: message.card, presentation: presentation, sentAt: sentAt) {
                send(presentation.status == .notConnected ? .connect(message, links) : .refresh(message))
            }
            ForEach(actions, id: \.rawURL) { action in
                if !isPayAction(action) {
                    linkButton(for: action, kind: .secondary)
                } else if presentation.payAction != .hidden {
                    payButton(for: action, payAction: presentation.payAction)
                }
            }
        }
        .frame(maxWidth: Self.maxWidth)
        .serviceLocale(message.locale)
        .dynamicTypeSize(...DynamicTypeSize.serviceCardMaximum)
        .onAppear { send(.appeared(message, sentAt: sentAt)) }
        .onDisappear { send(.disappeared(message)) }
        .onChange(of: message) { oldMessage, newMessage in
            send(.disappeared(oldMessage))
            send(.appeared(newMessage, sentAt: sentAt))
        }
    }
    
    @ViewBuilder
    private func payButton(for action: GuaMessageAction, payAction: ServiceCardPayAction) -> some View {
        if payAction == .openURL {
            linkButton(for: action, kind: .primary)
        } else {
            GuaMessageActionButton(label: action.label, icon: \.qrCode, kind: .primary) {
                send(.pay(message, links))
            }
        }
    }
    
    private func linkButton(for action: GuaMessageAction, kind: CompoundButtonStyle.Kind) -> some View {
        GuaMessageActionButton(label: action.label, kind: kind) {
            openURL(action.urlToOpen)
        }
        .accessibilityAddTraits(.isLink)
    }
    
    private func isPayAction(_ action: GuaMessageAction) -> Bool {
        message.card.pay?.isIdentical(to: action.rawURL) ?? false
    }
    
    private func send(_ action: TimelineViewServiceCardAction) {
        context?.send(viewAction: .handleServiceCardAction(action))
    }
}

extension DynamicTypeSize {
    /// Above this size a long amount no longer fits on its line.
    static let serviceCardMaximum = DynamicTypeSize.accessibility3
}

extension AttributedString {
    /// The same text no larger than the card below it. Its fonts come from the setting of the phone, not from the view it is in.
    func limitingFonts(to size: DynamicTypeSize) -> AttributedString {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let maximum = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        let bodyFont = UIFont.preferredFont(forTextStyle: .body)
        
        var text = self
        for run in runs {
            let font = run.uiKit.font ?? bodyFont
            if font.pointSize > maximum {
                text[run.range].uiKit.font = font.withSize(maximum)
            }
        }
        return text
    }
}

extension View {
    func serviceCardSheet(_ sheet: Binding<ServiceCardSheet?>, onDismiss: @escaping () -> Void) -> some View {
        self.sheet(item: sheet, onDismiss: onDismiss) { sheet in
            switch sheet {
            case .connect(let viewModel): ServiceConnectSheet(context: viewModel.context).serviceLocale(viewModel.context.viewState.locale)
            case .payment(let viewModel): ServicePaymentScreen(context: viewModel.context).serviceLocale(viewModel.context.viewState.locale)
            }
        }
    }
}

nonisolated extension RoomTimelineItemProtocol {
    var serviceCard: ServiceCardMessage? {
        (self as? TextRoomTimelineItem)?.content.serviceCard
    }
    
    /// The bubble ends with a card or with buttons, which the send info must not cover.
    var endsWithGuaControls: Bool {
        serviceCard != nil || !guaMessageActions.isEmpty
    }
}

// MARK: - Previews

struct ServiceCardStack_Previews: PreviewProvider, TestablePreview {
    /// Shows each card as if the service had answered for its ref.
    private static let viewModel: TimelineViewModel = {
        let viewModel = TimelineViewModel.mock(timelineKind: .live)
        viewModel.state.serviceCardPresentationProvider = { message in
            message.card.ref.flatMap(PreviewCard.init)?.presentation ?? ServiceCardPresentation(content: message.card.content,
                                                                                                status: .fixed,
                                                                                                isRefreshing: false,
                                                                                                payAction: .hidden)
        }
        return viewModel
    }()
    
    static var previews: some View {
        variants(of: "Open", [.announced, .partlyPaid, .adultsPaid])
        variants(of: "Settled", [.paid, .uncertain, .unavailable])
        variants(of: "Age", [.notConnected, .failedUpdate, .refreshing])
        variants(of: "Confirmation", [.confirmation, .confirmationPaid])
        
        // The card's own texts come from the service; the ones around them follow its approval.
        bubbles([.notConnected, .failedUpdate, .refreshing, .partlyPaid], locale: ServiceLocale("pt-BR"))
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Portuguese")
        
        bubbles([.partlyPaid, .confirmationPaid], theme: ChatTheme(wallpaper: .art(.glacierLake), bubbles: ChatArtwork.glacierLake.bubbles))
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Chat theme")
        bubbles([.partlyPaid, .confirmationPaid], theme: ChatTheme(wallpaper: .art(.glacierLake), bubbles: ChatArtwork.glacierLake.bubbles))
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Chat theme dark")
    }
    
    @ViewBuilder
    private static func variants(of name: String, _ cards: [PreviewCard]) -> some View {
        bubbles(cards)
            .previewLayout(.sizeThatFits)
            .previewDisplayName(name)
        bubbles(cards)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("\(name) dark")
        bubbles(cards)
            .dynamicTypeSize(.accessibility3)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("\(name) large text")
    }
    
    private static func bubbles(_ cards: [PreviewCard], theme: ChatTheme = .stock, locale: ServiceLocale? = nil) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(cards, id: \.self) { card in
                TextRoomTimelineView(timelineItem: card.timelineItem(locale: locale))
            }
        }
        .padding(.vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ChatBackgroundView(background: theme.wallpaper, mediaProvider: nil) }
        .chatTheme(theme)
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
    }
}

private enum PreviewCard: String {
    case announced, partlyPaid, adultsPaid, paid, uncertain, unavailable
    case notConnected, failedUpdate, refreshing
    case confirmation, confirmationPaid
    
    func timelineItem(locale: ServiceLocale?) -> TextRoomTimelineItem {
        var content = TextRoomTimelineItemContent(body: "", formattedBody: isConfirmation ? AttributedString("Hi Sam, I recorded the payment you sent.") : nil)
        content.actions = [("Pay", payURL), ("View class", "https://craft.example.org/pottery")].compactMap { label, address in
            guard !isConfirmation || address != payURL, let url = URL(string: address) else { return nil }
            return GuaMessageAction(label: label, rawURL: address, url: url)
        }
        content.serviceCard = ServiceCardMessage(source: .init(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!craft:example.org"),
                                                 card: card,
                                                 locale: locale)
        
        return TextRoomTimelineItem(id: .randomEvent,
                                    timestamp: .mock,
                                    isOutgoing: false,
                                    isEditable: false,
                                    canBeRepliedTo: true,
                                    sender: .init(id: "@craft:example.org", displayName: "Craft"),
                                    content: content)
    }
    
    var presentation: ServiceCardPresentation {
        ServiceCardPresentation(content: content, status: status, isRefreshing: self == .refreshing, payAction: payAction)
    }
    
    private var isConfirmation: Bool {
        self == .confirmation || self == .confirmationPaid
    }
    
    private var payURL: String {
        "https://craft.example.org/pottery/pay"
    }
    
    private var card: ServiceCard {
        ServiceCard(service: "https://craft.example.org",
                    ref: rawValue,
                    replacement: isConfirmation ? .quote(precedingHTML: "") : .body,
                    eyebrow: isConfirmation ? nil : .init(icon: .bell, text: "From the studio"),
                    content: content,
                    pay: isConfirmation ? nil : payURL)
    }
    
    private var status: ServiceCardStatus {
        let updatedAt = Calendar.current.date(bySettingHour: 14, minute: 32, second: 0, of: .now)
        return switch self {
        case .announced, .partlyPaid, .adultsPaid, .paid, .uncertain, .refreshing: .connected(asOf: updatedAt, hasFailed: false)
        case .failedUpdate: .connected(asOf: updatedAt, hasFailed: true)
        case .notConnected: .notConnected
        case .unavailable: .unavailable
        case .confirmation, .confirmationPaid: .fixed
        }
    }
    
    private var payAction: ServiceCardPayAction {
        switch self {
        case .announced, .partlyPaid, .adultsPaid, .failedUpdate, .refreshing: .paymentSheet
        case .notConnected: .connect
        case .paid, .uncertain, .unavailable, .confirmation, .confirmationPaid: .hidden
        }
    }
    
    private var content: ServiceCardContent {
        switch self {
        case .announced, .notConnected, .refreshing, .unavailable:
            course(value: .init(label: "Total · Adults and children", prefix: "R$", text: "4.350,00", detail: nil),
                   status: .init(tone: .neutral, text: "To pay", icon: nil),
                   rows: [row("Adults", "R$ 2.760,00"), row("Children", "R$ 1.590,00")])
        case .partlyPaid, .failedUpdate:
            course(value: .init(label: "Left · Adults and children", prefix: "R$", text: "2.800,00", detail: "of R$ 4.350,00 in all"),
                   status: .init(tone: .progress, text: "Deposit paid", icon: nil),
                   progress: 36,
                   rows: [row("Adults", "R$ 1.210,00", detail: "of R$ 2.760,00"), row("Children", "R$ 1.590,00")],
                   note: "A receipt still has to be checked.")
        case .adultsPaid:
            course(value: .init(label: "Left · Adults and children", prefix: "R$", text: "1.590,00", detail: "of R$ 4.350,00 in all"),
                   status: .init(tone: .attention, text: "Closing soon", icon: nil),
                   rows: [row("Adults", "Paid", detail: "R$ 2.760,00", tone: .positive), row("Children", "R$ 1.590,00")])
        case .paid:
            course(status: .init(tone: .positive, text: "All booked", icon: .check),
                   rows: [row("All tickets", "R$ 4.350,00"), row("Adults", "R$ 2.760,00"), row("Children", "R$ 1.590,00")],
                   note: "The receipts still have to be checked. There is no need to pay again.")
        case .uncertain:
            course(status: .init(tone: .neutral, text: "Ask before you pay", icon: .info),
                   rows: [row("Adults", "R$ 1.210,00", detail: "of R$ 2.760,00"),
                          row("Children", "Paid", detail: "R$ 1.590,00", tone: .positive),
                          row("Being checked", "R$ 1.210,00", isSeparated: true)],
                   note: "One booking is being checked, so the places may change.")
        case .confirmation:
            ServiceCardContent(title: "Pottery class · Adult tickets",
                               caption: nil,
                               value: .init(label: "Left to pay", prefix: "R$", text: "1.210,00", detail: "of R$ 2.760,00"),
                               status: .init(tone: .progress, text: "Deposit paid", icon: nil),
                               progress: 56,
                               progressText: "56% paid",
                               rows: [row("Paid now", "R$ 1.550,00"), row("Paid in total", "R$ 1.550,00")],
                               note: nil)
        case .confirmationPaid:
            ServiceCardContent(title: "Pottery class · Adults and children",
                               caption: nil,
                               value: nil,
                               status: .init(tone: .positive, text: "All booked", icon: .check),
                               progress: nil,
                               progressText: nil,
                               rows: [row("Paid now", "R$ 2.800,00", detail: "R$ 1.210,00 for adults, R$ 1.590,00 for children"),
                                      row("Paid in total", "R$ 4.350,00"),
                                      row("Price", "R$ 4.350,00")],
                               note: "Receipt recorded. It still has to be checked.")
        }
    }
    
    private func course(value: ServiceCardContent.Value? = nil,
                        status: ServiceCardContent.Status,
                        progress: Int? = nil,
                        rows: [ServiceCardContent.Row],
                        note: String? = nil) -> ServiceCardContent {
        ServiceCardContent(title: "Pottery class",
                           caption: "Starts 15 March",
                           value: value,
                           status: status,
                           progress: progress,
                           progressText: progress.map { "\($0)% paid" },
                           rows: rows,
                           note: note)
    }
    
    private func row(_ label: String, _ text: String, detail: String? = nil, tone: ServiceCardTone = .neutral, isSeparated: Bool = false) -> ServiceCardContent.Row {
        .init(label: label, text: text, detail: detail?.replacing("R$ ", with: "R$\u{00A0}"), tone: tone, isSeparated: isSeparated)
    }
}
