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
import UIKit

struct TimelineServiceCardTests {
    private let message = ServiceCardMessage(source: .init(senderID: "@craft:example.org", service: "https://craft.example.org", roomID: "!room:example.org"),
                                             card: .init(service: "https://craft.example.org",
                                                         ref: "pottery",
                                                         replacement: .body,
                                                         eyebrow: nil,
                                                         content: content,
                                                         pay: "https://craft.example.org/pay"))
    private let links = ServiceCardLinks(pay: "https://craft.example.org/pay", details: "https://craft.example.org/pottery")
    
    @Test
    func payingWithoutAConnectionShowsTheQuestion() throws {
        let viewModel = makeViewModel(isConnected: false)
        #expect(viewModel.state.serviceCardPresentationProvider?(message).payAction == .connect)
        
        viewModel.context.send(viewAction: .handleServiceCardAction(.pay(message, links)))
        guard case .connect = try #require(viewModel.context.serviceCardSheet) else {
            Issue.record("The question should be on screen.")
            return
        }
    }
    
    @Test(arguments: [(TimelineKind.live, true), (.detached, true), (.thread(rootEventID: "$root"), true), (.pinned, false), (.media(.mediaFilesScreen), false)])
    func receiptsAreOfferedWhereThereIsAPicker(timelineKind: TimelineKind, isOffered: Bool) throws {
        let viewModel = makeViewModel(timelineKind: timelineKind)
        viewModel.context.send(viewAction: .handleServiceCardAction(.pay(message, links)))
        #expect(try paymentSheet(of: viewModel).state.canSendReceipt == isOffered)
    }
    
    @Test
    func aSheetThatReplacedAnotherIsKept() throws {
        let viewModel = makeViewModel()
        var message = message
        message.locale = ServiceLocale("pt-BR")
        var receiptPickers: [(source: MediaPickerScreenSource, language: ServiceLocale?)] = []
        var otherPickerCount = 0
        let cancellable = viewModel.actions.sink { action in
            switch action {
            case .displayReceiptPicker(let source, let language):
                receiptPickers.append((source, language))
            case .displayCameraPicker, .displayMediaPicker, .displayDocumentPicker:
                otherPickerCount += 1
            default:
                break
            }
        }
        defer { cancellable.cancel() }
        
        viewModel.context.send(viewAction: .handleServiceCardAction(.pay(message, links)))
        let sheet = try paymentSheet(of: viewModel)
        viewModel.context.send(viewAction: .handleServiceCardAction(.sheetDismissed))
        #expect(viewModel.context.serviceCardSheet?.id == ObjectIdentifier(sheet))
        
        sheet.context.send(viewAction: .sendReceipt(.file))
        #expect(viewModel.context.serviceCardSheet == nil)
        #expect(receiptPickers.isEmpty)
        viewModel.context.send(viewAction: .handleServiceCardAction(.sheetDismissed))
        #expect(receiptPickers.map(\.source) == [.documents()])
        #expect(receiptPickers.map(\.language) == [ServiceLocale("pt-BR")])
        #expect(otherPickerCount == 0)
    }
    
    @Test
    func aDoubleTapOpensOneSheet() throws {
        let viewModel = makeViewModel()
        viewModel.context.send(viewAction: .handleServiceCardAction(.pay(message, links)))
        let sheet = try paymentSheet(of: viewModel)
        viewModel.context.send(viewAction: .handleServiceCardAction(.pay(message, links)))
        viewModel.context.send(viewAction: .handleServiceCardAction(.connect(message, links)))
        #expect(try paymentSheet(of: viewModel) === sheet)
    }
    
    // MARK: - Private
    
    private nonisolated static let content = ServiceCardContent(title: "Pottery class", caption: nil, value: nil, status: nil, progress: nil, progressText: nil, rows: [], note: nil)
    
    private func paymentSheet(of viewModel: TimelineViewModel) throws -> ServicePaymentScreenViewModel {
        guard case .payment(let sheet) = viewModel.context.serviceCardSheet else {
            throw NoPaymentSheet()
        }
        return sheet
    }
    
    private struct NoPaymentSheet: Error { }
    
    private func makeViewModel(timelineKind: TimelineKind = .live, isConnected: Bool = true) -> TimelineViewModel {
        let source = message.source
        let snapshot = ServiceCardSnapshot(content: Self.content, pay: .sheet, asOf: .now, refreshAfter: 300)
        let connection = ServiceConnection(token: ServiceSecret("token"),
                                           expiresAt: .distantFuture,
                                           sources: [source],
                                           snapshots: ["pottery": .init(snapshot: snapshot, receivedAt: .now)])
        let approvals = ServiceCardApprovedList(ServiceCardApprovedList.hash(senderID: source.senderID, service: source.service, roomID: source.roomID))
        let serviceCards = ServiceCards.mock(approvals: approvals, connections: isConnected ? [source.service: connection] : [:])
        
        // The question to connect needs a window to show the service's page over.
        let windowManager = WindowManagerMock()
        windowManager.mainWindow = UIWindow()
        let appMediator = AppMediatorMock(.init())
        appMediator.windowManager = windowManager
        
        return TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(name: "")),
                                 timelineController: TimelineControllerMock(.init(timelineKind: timelineKind)),
                                 userSession: UserSessionMock(.init(serviceCards: serviceCards)),
                                 mediaPlayerProvider: MediaPlayerProviderMock(),
                                 userIndicatorController: UserIndicatorControllerMock(),
                                 appMediator: appMediator,
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 emojiProvider: EmojiProvider(userSettings: .mock()),
                                 linkMetadataProvider: LinkMetadataProvider(),
                                 timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
}
