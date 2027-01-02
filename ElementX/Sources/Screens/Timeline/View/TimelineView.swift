//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import Translation
import WysiwygComposer

struct TimelineView: View {
    @ObservedObject var timelineContext: TimelineViewModel.Context
    @State private var dragOver = false
    @State private var messageMenuInfo: TimelineItemActionMenuInfo?
    
    var body: some View {
        TimelineViewRepresentable()
            .id(timelineContext.viewState.roomID)
            // It is tempting to inject these environment values last to avoid also injecting them into the sheets,
            // and that approach works great on iOS. But it doesn't work on macOS (as of 15.5) where the app goes 💥
            .environmentObject(timelineContext)
            .environment(\.timelineContext, timelineContext)
            .environment(\.focussedEventID, timelineContext.viewState.timelineState.focussedEvent?.eventID)
            .alert(item: $timelineContext.alertInfo)
            .sheet(item: $timelineContext.manageMemberViewModel) {
                ManageRoomMemberSheetView(context: $0.context)
            }
            .sheet(item: $timelineContext.debugInfo) { TimelineItemDebugView(info: $0) }
            .sheet(item: $timelineContext.stickerSheetViewModel) { TimelineStickerSheet(context: $0.context) }
            .serviceCardSheet($timelineContext.serviceCardSheet) { timelineContext.send(viewAction: .handleServiceCardAction(.sheetDismissed)) }
            .sheet(item: $timelineContext.redactConfirmationInfo) { info in
                RedactConfirmationView { reason in
                    timelineContext.send(viewAction: .redactConfirmed(itemID: info.id, reason: reason))
                }
            }
            .sheet(item: actionMenuSheetInfo) { info in
                if let actions = menuActions(for: info.item) {
                    TimelineItemMenu(item: info.item, actions: actions)
                        .environmentObject(timelineContext)
                }
            }
            .fullScreenCover(item: $messageMenuInfo) { info in
                Group {
                    if let actions = menuActions(for: info.item) {
                        MessageMenuOverlay(item: info.item,
                                           actions: actions,
                                           presentation: info.presentation,
                                           groupStyle: timelineContext.viewState.timelineState.itemsDictionary[info.item.id.uniqueID]?.groupStyle ?? .single) {
                            timelineContext.actionMenuInfo = nil
                        }
                        .environmentObject(timelineContext)
                        .environment(\.timelineContext, timelineContext)
                        .chatTheme(timelineContext.viewState.effectiveChatTheme)
                    } else {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { timelineContext.actionMenuInfo = nil }
                    }
                }
                .presentationBackground(.clear)
            }
            .onChange(of: timelineContext.actionMenuInfo) { _, info in
                setMessageMenuInfo(info?.presentation.anchor == nil ? nil : info)
            }
            .sheet(item: $timelineContext.textSelectionInfo) { info in
                MessageTextSelectionSheet(info: info)
            }
            .sheet(item: $timelineContext.reactionSummaryInfo) {
                ReactionsSummaryView(reactions: $0.reactions,
                                     members: timelineContext.viewState.members,
                                     mediaProvider: timelineContext.mediaProvider,
                                     selectedReactionKey: $0.selectedKey)
                    .edgesIgnoringSafeArea([.bottom])
            }
            .sheet(item: $timelineContext.readReceiptsSummaryInfo) {
                ReadReceiptsSummaryView(orderedReadReceipts: $0.orderedReceipts)
                    .environmentObject(timelineContext)
            }
            .translationPresentation(isPresented: $timelineContext.showTranslation, text: timelineContext.textToBeTranslated ?? "")
            .onChange(of: timelineContext.showTranslation) { oldValue, newValue in
                if oldValue, !newValue {
                    // clear texts after translation was dismissed
                    timelineContext.textToBeTranslated = nil
                }
            }
            .onDrop(of: ["public.item", "public.file-url"], isTargeted: $dragOver) { providers -> Bool in
                let supportedProviders = providers.filter(\.isSupportedForPasteOrDrop)
                
                guard !supportedProviders.isEmpty else {
                    return false
                }
                
                timelineContext.send(viewAction: .handlePasteOrDrop(providers: supportedProviders))
                return true
            }
    }
    
    /// The overlay animates itself, so the cover is presented and removed without the system slide.
    private func setMessageMenuInfo(_ info: TimelineItemActionMenuInfo?) {
        guard info != messageMenuInfo else { return }
        withTransaction(\.disablesAnimations, true) {
            messageMenuInfo = info
        }
    }
    
    private var actionMenuSheetInfo: Binding<TimelineItemActionMenuInfo?> {
        Binding {
            timelineContext.actionMenuInfo?.presentation == .sheet ? timelineContext.actionMenuInfo : nil
        } set: { info in
            timelineContext.actionMenuInfo = info
        }
    }
    
    private func menuActions(for item: EventBasedTimelineItemProtocol) -> TimelineItemMenuActions? {
        timelineContext.viewState.menuActionProvider(for: item).makeActions()
    }
}

/// A table view wrapper that displays the timeline of a room.
struct TimelineViewRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var viewModelContext: TimelineViewModel.Context
    
    func makeUIViewController(context: Context) -> TimelineTableViewController {
        TimelineTableViewController(coordinator: context.coordinator,
                                    isScrolledToBottom: $viewModelContext.isScrolledToBottom,
                                    isReadMarkerVisible: $viewModelContext.isReadMarkerVisible,
                                    hasNewMessagesAtBottom: $viewModelContext.hasNewMessagesAtBottom,
                                    floatingDate: $viewModelContext.floatingDate,
                                    scrollToBottomPublisher: viewModelContext.viewState.timelineState.scrollToBottomPublisher,
                                    scrollToFirstItemForDatePublisher: viewModelContext.viewState.timelineState.scrollToFirstItemForDatePublisher,
                                    scrollToReadMarkerPublisher: viewModelContext.viewState.timelineState.scrollToReadMarkerPublisher,
                                    readingPosition: viewModelContext.viewState.timelineState.readingPosition)
    }
    
    func updateUIViewController(_ uiViewController: TimelineTableViewController, context: Context) {
        context.coordinator.update(tableViewController: uiViewController)
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(viewModelContext: viewModelContext)
    }
    
    // MARK: - Coordinator
    
    class Coordinator {
        let context: TimelineViewModel.Context
        
        init(viewModelContext: TimelineViewModel.Context) {
            context = viewModelContext
        }
        
        /// Updates the specified table view's properties from the current view state.
        func update(tableViewController: TimelineTableViewController) {
            if tableViewController.isSwitchingTimelines != context.viewState.timelineState.isSwitchingTimelines {
                // Must come before timelineItemsDictionary in order to disable animations.
                tableViewController.isSwitchingTimelines = context.viewState.timelineState.isSwitchingTimelines
            }
            if tableViewController.timelineItemsDictionary != context.viewState.timelineState.itemsDictionary {
                tableViewController.timelineItemsDictionary = context.viewState.timelineState.itemsDictionary
            }
            if tableViewController.paginationState != context.viewState.timelineState.paginationState {
                tableViewController.paginationState = context.viewState.timelineState.paginationState
            }
            if tableViewController.isLive != context.viewState.timelineState.isLive {
                tableViewController.isLive = context.viewState.timelineState.isLive
            }
            if tableViewController.focussedEvent != context.viewState.timelineState.focussedEvent {
                tableViewController.focussedEvent = context.viewState.timelineState.focussedEvent
            }
            if tableViewController.hideTimelineMedia != context.viewState.hideTimelineMedia {
                tableViewController.hideTimelineMedia = context.viewState.hideTimelineMedia
            }
            if tableViewController.readMarkerUniqueID != context.viewState.timelineState.readMarkerUniqueID {
                tableViewController.readMarkerUniqueID = context.viewState.timelineState.readMarkerUniqueID
            }
            if tableViewController.chatTheme != context.viewState.effectiveChatTheme {
                tableViewController.chatTheme = context.viewState.effectiveChatTheme
            }
            
            if tableViewController.typingMembers.members != context.viewState.typingMembers {
                tableViewController.setTypingMembers(context.viewState.typingMembers)
            }
        }
        
        func send(viewAction: TimelineViewAction) {
            context.send(viewAction: viewAction)
        }
    }
}

// MARK: - Previews

struct TimelineView_Previews: PreviewProvider { // Not testable as this preview is built the same way as RoomScreen.
    static let roomProxyMock = JoinedRoomProxyMock(.init(id: "stable_id",
                                                         name: "Preview room"))
    static let roomViewModel = RoomScreenViewModel.mock(roomProxyMock: roomProxyMock)
    static let composerViewModel = ComposerToolbarViewModel.mock()
    static let timelineViewModel = TimelineViewModel(roomProxy: roomProxyMock,
                                                     timelineController: TimelineControllerMock(.init()),
                                                     userSession: UserSessionMock(.init()),
                                                     mediaPlayerProvider: MediaPlayerProviderMock(),
                                                     userIndicatorController: UserIndicatorControllerMock(),
                                                     appMediator: AppMediatorMock(.init()),
                                                     analyticsService: AnalyticsServiceMock(.init()),
                                                     emojiProvider: EmojiProvider(userSettings: .mock()),
                                                     linkMetadataProvider: LinkMetadataProvider(),
                                                     timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    
    static var previews: some View {
        ElementNavigationStack {
            RoomScreen(context: roomViewModel.context,
                       timelineContext: timelineViewModel.context,
                       composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
    }
}
