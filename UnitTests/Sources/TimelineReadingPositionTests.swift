//
// Copyright 2027 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import Testing

@MainActor
struct TimelineReadingPositionTests {
    private let windows = TestWindows()
    private let context: TimelineViewModel.Context
    private let viewModel: TimelineViewModel
    private let controller: UIHostingController<TimelineHost>
    
    init() async throws {
        let items = (0..<80).map { index in
            let wordCount = switch index {
            case 0: 60
            case 2, 78: 200 // Taller than the screen.
            default: index % 7 * 4 + 1
            }
            return TextRoomTimelineItem(id: .event(uniqueID: .init("\(index)"), eventOrTransactionID: .eventID("$\(index)")),
                                        timestamp: .mock,
                                        isOutgoing: index.isMultiple(of: 3),
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: .init(id: index.isMultiple(of: 3) ? "@me:example.com" : "@bob:example.com"),
                                        content: .init(body: String(repeating: "Message \(index) ", count: wordCount)))
        }
        let timelineController = TimelineControllerMock(.init(timelineItems: items))
        viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(name: "")),
                                      timelineController: timelineController,
                                      userSession: UserSessionMock(.init()),
                                      mediaPlayerProvider: MediaPlayerProviderMock(),
                                      userIndicatorController: UserIndicatorControllerMock(),
                                      appMediator: AppMediatorMock(.init()),
                                      analyticsService: AnalyticsServiceMock(.init()),
                                      emojiProvider: EmojiProvider(userSettings: .mock()),
                                      linkMetadataProvider: LinkMetadataProvider(),
                                      timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        context = viewModel.context
        controller = UIHostingController(rootView: TimelineHost(context: context, viewID: 0, width: 380))
        try windows.show(controller)
        try await settle()
    }
    
    @Test
    func recreatedTimelineShowsTheSameMessage() async throws {
        let firstTableView = try tableView()
        try await scroll(to: 1500)
        let expected = try #require(anchor)
        
        try await show(viewID: 1, width: 260)
        #expect(try tableView() !== firstTableView)
        #expect(try itemIDAtBottomEdge() == expected.itemID)
        
        try await show(viewID: 2, width: 380)
        #expect(try itemIDAtBottomEdge() == expected.itemID)
    }
    
    @Test
    func resizedTimelineShowsTheSameMessage() async throws {
        let firstTableView = try tableView()
        try await scroll(to: 1500)
        let expected = try #require(anchor)
        
        try await show(viewID: 0, width: 260)
        #expect(try tableView() === firstTableView)
        #expect(try itemIDAtBottomEdge() == expected.itemID)
    }
    
    @Test(arguments: [1, 77])
    func recreatedTimelineShowsTheSamePartOfATallMessage(row: Int) async throws {
        let indexPath = IndexPath(row: row, section: 1)
        try tableView().scrollToRow(at: indexPath, at: .top, animated: false)
        try await settle()
        let message = try tableView().rectForRow(at: indexPath)
        try #require(message.height > 1000)
        try tableView().setContentOffset(.init(x: 0, y: message.minY + 0.85 * message.height), animated: false)
        try await settle()
        let expected = try #require(anchor)
        #expect(expected.itemID == .init("\(79 - row)"))
        
        try await show(viewID: 1, width: 260)
        let restored = try #require(anchor)
        #expect(restored.itemID == expected.itemID)
        #expect(abs(restored.hiddenFraction - expected.hiddenFraction) < 0.02)
    }
    
    @Test
    func recreatedTimelineStaysAtTheEnd() async throws {
        #expect(try tableView().contentOffset.y <= 0)
        
        try await show(viewID: 1, width: 260)
        #expect(try tableView().contentOffset.y <= 0)
        #expect(anchor == nil)
    }
    
    // MARK: - Helpers
    
    private struct TimelineHost: View {
        let context: TimelineViewModel.Context
        let viewID: Int
        let width: CGFloat
        
        var body: some View {
            ElementX.TimelineView(timelineContext: context)
                .id(viewID)
                .frame(width: width, height: 500)
        }
    }
    
    private var anchor: TimelineReadingPosition.Anchor? {
        context.viewState.timelineState.readingPosition.anchor
    }
    
    private func show(viewID: Int, width: CGFloat) async throws {
        controller.rootView = TimelineHost(context: context, viewID: viewID, width: width)
        try await settle()
    }
    
    /// Scrolls in steps that are smaller than the screen, so that the table view measures each message.
    private func scroll(to offset: CGFloat) async throws {
        for y in stride(from: 300, to: offset, by: 300) {
            try tableView().setContentOffset(.init(x: 0, y: y), animated: false)
            try tableView().layoutIfNeeded()
        }
        try tableView().setContentOffset(.init(x: 0, y: offset), animated: false)
        try await settle()
    }
    
    private func settle() async throws {
        for _ in 0..<5 {
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }
    
    private func tableView() throws -> UITableView {
        var views: [UIView] = [controller.view]
        while !views.isEmpty, !(views[0] is UITableView) {
            views.append(contentsOf: views.removeFirst().subviews)
        }
        return try #require(views.first as? UITableView)
    }
    
    private func itemIDAtBottomEdge() throws -> TimelineItemIdentifier.UniqueID? {
        let tableView = try tableView()
        let bottomEdge = tableView.contentOffset.y + tableView.adjustedContentInset.top + 1
        return tableView.visibleCells.compactMap { $0 as? TimelineItemCell }.first { $0.frame.maxY > bottomEdge }?.item?.identifier.uniqueID
    }
}
