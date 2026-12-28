//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import SwiftUI
import Testing

struct ExpressionPanelHeightsTests {
    @Test
    func opensAtSixtyPercentUnlessTheKeyboardWasTaller() {
        #expect(ExpressionPanelHeights(screenHeight: 800, keyboardHeight: 336, bottomInset: 34).opening == 446)
        #expect(ExpressionPanelHeights(screenHeight: 800, keyboardHeight: nil, bottomInset: 0).opening == 480)
        #expect(ExpressionPanelHeights(screenHeight: 600, keyboardHeight: 400, bottomInset: 0).opening == 400)
        #expect(ExpressionPanelHeights(screenHeight: 800, keyboardHeight: nil, bottomInset: 34).expanded == 646)
    }
    
    @Test
    func dragsSettleOnTheNearestHeightOrClose() {
        let heights = ExpressionPanelHeights(screenHeight: 800, keyboardHeight: nil, bottomInset: 0)
        
        #expect(heights.presentation(afterDraggingTo: 480) == .compact)
        #expect(heights.presentation(afterDraggingTo: 450) == .compact)
        #expect(heights.presentation(afterDraggingTo: 430) == .hidden)
        #expect(heights.presentation(afterDraggingTo: 600) == .expanded)
        #expect(heights.presentation(afterDraggingTo: 560) == .compact)
    }
    
    @Test
    func dragsOnlyCloseAPanelTheKeyboardReduced() {
        let heights = ExpressionPanelHeights(screenHeight: 800, keyboardHeight: nil, bottomInset: 0)
        
        for presentation in [ExpressionPanelPresentation.compact, .expanded] {
            #expect(heights.presentation(afterDragging: presentation, from: 250, downBy: -300) == presentation)
            #expect(heights.presentation(afterDragging: presentation, from: 250, downBy: 40) == presentation)
            #expect(heights.presentation(afterDragging: presentation, from: 250, downBy: 41) == .hidden)
        }
    }
    
    @Test
    func dragsChangeTheHeightWhileTheShortcutsBarOfAHardwareKeyboardShows() {
        let heights = ExpressionPanelHeights(screenHeight: 834, keyboardHeight: nil, bottomInset: 20)
        
        #expect(heights.presentation(afterDragging: .expanded, from: 550, downBy: -50) == .expanded)
        #expect(heights.presentation(afterDragging: .expanded, from: 550, downBy: 10) == .expanded)
        #expect(heights.presentation(afterDragging: .expanded, from: 550, downBy: 60) == .compact)
        #expect(heights.presentation(afterDragging: .expanded, from: 550, downBy: 120) == .hidden)
        #expect(heights.presentation(afterDragging: .compact, from: heights.opening, downBy: -150) == .expanded)
    }
    
    @MainActor
    @Test(arguments: [ExpressionPanelPresentation.compact, .expanded], [ChatScreen.large, .small])
    func panelGetsTheHeightBetweenTheMessageFieldAndTheKeyboard(presentation: ExpressionPanelPresentation, screen: ChatScreen) async throws {
        let viewModel = ExpressionPanelPreviewFixtures.viewModel(tab: .stickers)
        viewModel.context.send(viewAction: .setPresentation(presentation))
        let fullHeight = screen.height * (presentation == .expanded ? ExpressionPanelHeights.expandedFraction : ExpressionPanelHeights.openingFraction)
        let frames = ChatFrames()
        let chat = { ChatWithPanel(context: viewModel.context, screen: screen, bottomInset: $0, frames: frames) }
        let controller = UIHostingController(rootView: chat(0))
        controller.safeAreaRegions = []
        let windows = TestWindows()
        try windows.show(controller)
        try await waitUntil { abs(frames.panel.height - fullHeight) < 1 }
        
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        controller.rootView = chat(screen.keyboardHeight)
        try await waitUntil { abs(frames.panel.maxY - (screen.height - screen.keyboardHeight)) < 1 }
        
        #expect(abs(frames.messageField.minY - screen.titleBarHeight) < 1)
        #expect(abs(frames.panel.minY - frames.messageField.maxY) < 1)
        
        controller.rootView = chat(0)
        NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
        try await waitUntil { abs(frames.panel.height - fullHeight) < 1 }
    }
}

nonisolated struct ChatScreen: Sendable {
    static let large = ChatScreen(height: 874, titleBarHeight: 116, keyboardHeight: 335)
    static let small = ChatScreen(height: 667, titleBarHeight: 64, keyboardHeight: 260)
    
    let height: CGFloat
    let titleBarHeight: CGFloat
    let keyboardHeight: CGFloat
}

@MainActor
private final class ChatFrames {
    var messageField = CGRect.zero
    var panel = CGRect.zero
}

/// The chat screen's layout around the panel.
private struct ChatWithPanel: View {
    let context: ExpressionPanelViewModelType.Context
    let screen: ChatScreen
    let bottomInset: CGFloat
    let frames: ChatFrames
    
    var body: some View {
        Color.clear
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 88)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chat")) } action: { frames.messageField = $0 }
                    ExpressionPanel(context: context, screenHeight: screen.height)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chat")) } action: { frames.panel = $0 }
                }
            }
            .safeAreaPadding(.top, screen.titleBarHeight)
            .safeAreaPadding(.bottom, bottomInset)
            .frame(width: 375, height: screen.height)
            .coordinateSpace(.named("chat"))
    }
}
