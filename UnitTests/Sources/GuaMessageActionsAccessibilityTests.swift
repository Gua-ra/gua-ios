//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import XCTest

@MainActor
final class GuaMessageActionsAccessibilityTests: XCTestCase {
    private typealias SetAutomationEnabled = @convention(c) (Int32) -> Void
    
    private var setAutomationEnabled: SetAutomationEnabled?
    
    /// SwiftUI builds its accessibility tree only while an assistive technology runs, and UI automation counts as one.
    override func setUpWithError() throws {
        let library = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let symbol = try XCTUnwrap(dlsym(library, "_AXSSetAutomationEnabled"))
        setAutomationEnabled = unsafeBitCast(symbol, to: SetAutomationEnabled.self)
        setAutomationEnabled?(1)
    }
    
    override func tearDown() {
        setAutomationEnabled?(0)
    }
    
    func testTheBubbleReadsItsButtonsAndOpensThem() async throws {
        let url = "https://bills.example.org/statement/2026-08"
        let html = "August statement<br><a href=\"\(url)\">View statement</a>"
        let json = """
        {"content":{"msgtype":"m.text","body":"x","format":"org.matrix.custom.html","formatted_body":"August statement<br><a href='\(url)'>View statement</a>",\
        "global.gua.actions":[{"type":"open_url","label":"View statement","url":"\(url)"}]}}
        """
        let content = TextRoomTimelineItemContent(body: "",
                                                  formattedBody: AttributedStringBuilder(mentionBuilder: MentionBuilder()).fromHTML(html),
                                                  formattedBodyHTMLString: html)
            .addingGuaMessageActions(latestJSON: json)
        let item = TextRoomTimelineItem(id: .randomEvent,
                                        timestamp: .mock,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: .init(id: "@bills:example.org", displayName: "Bills"),
                                        content: content)
        
        var openedURL: URL?
        let view = TextRoomTimelineView(timelineItem: item)
            .environmentObject(TimelineViewModel.mock.context)
            .environment(\.openURL, OpenURLAction { url in
                openedURL = url
                return .handled
            })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        
        let bubble = try XCTUnwrap(accessibilityElements(in: window).first { $0.accessibilityLabel?.contains("August statement") == true })
        let label = try XCTUnwrap(bubble.accessibilityLabel)
        XCTAssertEqual(label.components(separatedBy: "View statement").count, 2, "Read once, for the button that replaced the link: \(label)")
        
        let action = try XCTUnwrap(bubble.accessibilityCustomActions?.first { $0.name == "View statement" })
        XCTAssertEqual(action.actionHandler?(action), true)
        XCTAssertEqual(openedURL?.absoluteString, url)
    }
    
    private func accessibilityElements(in container: NSObject) -> [NSObject] {
        let children = container.accessibilityElements?.compactMap { $0 as? NSObject } ?? (container as? UIView)?.subviews ?? []
        return container.isAccessibilityElement ? [container] : children.flatMap(accessibilityElements)
    }
}
