//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import SwiftUI

struct StickerRoomTimelineView: View {
    @Environment(\.timelineContext) private var context
    @Environment(\.chatBubbleColor) private var chatBubbleColor
    let timelineItem: StickerRoomTimelineItem
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            ContentScanningView(contentScannerService: context?.contentScannerService,
                                mediaSource: timelineItem.imageInfo.source) {
                LoadableImage(mediaSource: timelineItem.imageInfo.source,
                              isAnimated: timelineItem.imageInfo.isAnimated,
                              mediaType: .timelineItem(uniqueID: timelineItem.id.uniqueID),
                              blurhash: timelineItem.blurhash,
                              size: timelineItem.imageInfo.size,
                              mediaProvider: context?.mediaProvider) {
                    placeholder
                }
                .scaledToFit()
                .timelineStickerFrame(imageInfo: timelineItem.imageInfo)
                .overlay(alignment: .topLeading) {
                    StickerAnimatedImageBadge(isAnimated: timelineItem.isAnimated)
                }
                .environment(\.onManualImageLoad) {
                    context?.send(viewAction: .mediaTapped(itemID: timelineItem.id))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(L10n.commonSticker), \(timelineItem.body)")
                .onTapGesture {
                    context?.send(viewAction: .mediaTapped(itemID: timelineItem.id))
                }
            } scanningContent: {
                placeholder
                    .overlay { ProgressView() }
                    .timelineStickerFrame(imageInfo: timelineItem.imageInfo)
            } unsafeContent: { failure in
                ContentScanningFailureView(failure: failure)
            }
        }
    }
    
    private var placeholder: some View {
        Rectangle()
            .foregroundColor(timelineItem.isOutgoing ? chatBubbleColor.outgoingColor : .compound._bgBubbleIncoming)
            .opacity(0.3)
    }
}

struct StickerRoomTimelineView_Previews: PreviewProvider, TestablePreview {
    static let viewModel = TimelineViewModel.mock
    static let scanningViewModel = TimelineViewModel.mock(contentScannerService: ContentScannerServiceMock(.init(scanResult: nil)))
    static let unsafeViewModel = TimelineViewModel.mock(contentScannerService: ContentScannerServiceMock(.init(scanResult: false)))
    static let animatedViewModel = {
        let viewModel = TimelineViewModel.mock()
        (viewModel.context.mediaProvider as? MediaProviderMock)?.imageFromSourceSizeClosure = { _, _ in StickerPreviewImages.animatedSticker(0) }
        return viewModel
    }()
    
    static var previews: some View {
        VStack(spacing: 20.0) {
            StickerRoomTimelineView(timelineItem: makeTimelineItem(body: "Some image"))
            
            StickerRoomTimelineView(timelineItem: makeTimelineItem(body: "Blurhashed image",
                                                                   blurhash: "L%KUc%kqS$RP?Ks,WEf8OlrqaekW"))
        }
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
        
        VStack(spacing: 20.0) {
            StickerRoomTimelineView(timelineItem: makeTimelineItem(body: "Scanning image"))
                .environmentObject(scanningViewModel.context)
                .environment(\.timelineContext, scanningViewModel.context)
            
            StickerRoomTimelineView(timelineItem: makeTimelineItem(body: "Unsafe image"))
                .environmentObject(unsafeViewModel.context)
                .environment(\.timelineContext, unsafeViewModel.context)
        }
        .environmentObject(viewModel.context)
        .previewDisplayName("Content Scanner")
        
        heldAnimatedSticker(over: .sand)
            .previewDisplayName("Held animated sticker")
        heldAnimatedSticker(over: .night)
            .environment(\.colorScheme, .dark)
            .previewDisplayName("Held animated sticker dark")
    }
    
    /// With the Play GIFs setting off, an animated sticker over a wallpaper shows its first frame and the GIF badge.
    private static func heldAnimatedSticker(over preset: ChatBackgroundPreset) -> some View {
        StickerRoomTimelineView(timelineItem: makeTimelineItem(body: "Animated sticker", imageInfo: animatedImageInfo))
            .padding(.vertical, 8)
            .environment(\.playsAnimatedImages, false)
            .environment(\.chatBackgroundActive, true)
            .background { ChatBackgroundView(background: .preset(preset), mediaProvider: nil) }
            .environmentObject(animatedViewModel.context)
            .environment(\.timelineContext, animatedViewModel.context)
    }
    
    private static var animatedImageInfo: ImageInfoProxy {
        guard let source = try? MediaSourceProxy(url: .mockMXCImage, mimeType: "image/gif") else {
            fatalError("Invalid mock media source URL")
        }
        return ImageInfoProxy(source: source, width: 160, height: 160, mimeType: "image/gif", fileSize: 3000, isAnimated: true)
    }
    
    private static func makeTimelineItem(body: String, blurhash: String? = nil, imageInfo: ImageInfoProxy = .mockImage) -> StickerRoomTimelineItem {
        StickerRoomTimelineItem(id: .randomEvent,
                                body: body,
                                timestamp: .mock,
                                isOutgoing: false,
                                isEditable: false,
                                canBeRepliedTo: true,
                                sender: .init(id: "Bob"),
                                imageInfo: imageInfo,
                                blurhash: blurhash)
    }
}
