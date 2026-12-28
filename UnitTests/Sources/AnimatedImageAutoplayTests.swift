//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

@testable import ElementX
import Kingfisher
import SwiftUI
import Testing

@MainActor
final class AnimatedImageAutoplayTests {
    private let gifFile = ExpressionPanelPreviewFixtures.gifItems[0].preview?.animated
    private let gifProvider = ExpressionPanelPreviewFixtures.gifPreviewViewModel().context.viewState.gifProvider
    
    // The system's Auto-Play Animated Images stays the same while these run, so one of the two cases differs from it.
    @Test(arguments: [true, false])
    func firstFrameFollowsTheSetting(isOn: Bool) throws {
        let appSettings = AppSettings.volatile()
        appSettings.guaPlayGifsAutomatically = isOn
        let probe = AutoplayProbe()
        
        let window = try host(probe.playsAnimatedImages(following: appSettings))
        defer { window.isHidden = true }
        
        #expect(probe.recorder.values.first == isOn)
        #expect(probe.recorder.values.allSatisfy { $0 == isOn })
    }
    
    @Test
    func withoutAppSettingsGIFsKeepPlaying() throws {
        let probe = AutoplayProbe()
        
        let window = try host(probe.playsAnimatedImages(following: nil))
        defer { window.isHidden = true }
        
        #expect(!probe.recorder.values.isEmpty)
        #expect(probe.recorder.values.allSatisfy { $0 })
    }
    
    @Test
    func changingTheSettingReachesShownViews() async throws {
        let appSettings = AppSettings.volatile()
        let probe = AutoplayProbe()
        let window = try host(probe.playsAnimatedImages(following: appSettings))
        defer { window.isHidden = true }
        
        appSettings.guaPlayGifsAutomatically = false
        try await waitUntil(window) { probe.recorder.values.last == false }
        
        appSettings.guaPlayGifsAutomatically = true
        try await waitUntil(window) { probe.recorder.values.last == true }
    }
    
    @Test(arguments: [true, false])
    func gridTileFollowsTheSetting(isOn: Bool) async throws {
        let file = try #require(gifFile)
        let window = try host(GifImage(file: file, provider: gifProvider)
            .environment(\.playsAnimatedImages, isOn))
        defer { window.isHidden = true }
        
        let imageView = try await animatedImageView(in: window)
        #expect(imageView.autoPlayAnimatedImage == isOn)
    }
    
    @Test
    func previewSheetPlaysWithTheSettingOff() async throws {
        let viewModel = ExpressionPanelPreviewFixtures.gifPreviewViewModel()
        let window = try host(GifPreviewSheet(context: viewModel.context)
            .environment(\.playsAnimatedImages, false))
        defer { window.isHidden = true }
        
        let imageView = try await animatedImageView(in: window)
        #expect(imageView.autoPlayAnimatedImage)
    }
    
    @Test
    func timelineGifFollowsTheSetting() async throws {
        let still = AutoplayProbe.Recorder()
        let stillWindow = try host(timelineGif(named: "still", rendered: still)
            .environment(\.playsAnimatedImages, false))
        defer { stillWindow.isHidden = true }
        let playingWindow = try host(timelineGif(named: "playing", rendered: AutoplayProbe.Recorder())
            .environment(\.playsAnimatedImages, true))
        defer { playingWindow.isHidden = true }
        
        _ = try await animatedImageView(in: playingWindow)
        try await waitUntil(stillWindow) { !still.values.isEmpty }
        // The still GIF started loading first, so by now it would be animating if the setting were ignored.
        #expect(animatedImageViews(in: stillWindow).isEmpty)
    }
    
    @Test
    func aGifThatWasJustSentLoadsFromItsNewAddress() async throws {
        let echo = try MediaSourceProxy(url: #require(URL(string: "mxc://send-queue.localhost/1")), mimeType: "image/webp")
        let sent = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/sent")), mimeType: "image/webp")
        let data = StickerPreviewImages.pngData(0)
        let mediaProvider = MediaProviderMock(.init())
        mediaProvider.imageFromSourceSizeClosure = { _, _ in nil }
        mediaProvider.loadImageDataFromSourceClosure = { $0 == sent ? .success(data) : .failure(.failedRetrievingImage) }
        let model = SentImageModel(mediaSource: echo)
        let window = try host(SentImage(model: model, mediaProvider: mediaProvider))
        defer { window.isHidden = true }
        try await waitUntil(window) { mediaProvider.loadImageDataFromSourceCallsCount == 1 }
        
        model.mediaSource = sent
        
        _ = try await animatedImageView(in: window)
        #expect(mediaProvider.loadImageDataFromSourceReceivedSource == sent)
    }
    
    @Test(arguments: [true, false])
    func gifBadgeShowsOnlyWhenTheSettingIsOff(isOn: Bool) {
        let controller = UIHostingController(rootView: AnimatedImageBadge().environment(\.playsAnimatedImages, isOn))
        
        let size = controller.sizeThatFits(in: CGSize(width: 200, height: 200))
        
        #expect((size == .zero) == isOn)
    }
    
    @Test(arguments: [("image/webp", true, true), ("image/gif", false, true), ("image/png", false, false)])
    func aStickerIsAnimatedWhenTheSettingWouldHoldIt(mimeType: String, isAnimatedFlag: Bool, isAnimated: Bool) throws {
        let source = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/sticker")), mimeType: mimeType)
        let sticker = StickerRoomTimelineItem(id: .randomEvent, body: "Cat", timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                              sender: .init(id: "@bob:gua.test"),
                                              imageInfo: ImageInfoProxy(source: source, width: 160, height: 160, mimeType: mimeType, fileSize: 1, isAnimated: isAnimatedFlag))
        
        #expect(sticker.isAnimated == isAnimated)
    }
    
    @Test(arguments: [(true, false, true, true), (true, true, true, false), (true, false, false, false), (false, false, true, false)])
    func aTimelineStickerShowsTheGifBadgeWhileTheSettingHoldsItAndItIsShown(isAnimated: Bool, playsAnimatedImages: Bool, isShown: Bool, showsBadge: Bool) {
        let badge = StickerAnimatedImageBadge(isAnimated: isAnimated)
            .environment(\.playsAnimatedImages, playsAnimatedImages)
            .environment(\.shouldAutomaticallyLoadImages, isShown)
        
        let size = UIHostingController(rootView: badge).sizeThatFits(in: CGSize(width: 200, height: 200))
        
        #expect((size != .zero) == showsBadge)
    }
    
    @Test
    func theGifBadgeTextIsLightInDarkMode() throws {
        let renderer = ImageRenderer(content: AnimatedImageBadge()
            .environment(\.playsAnimatedImages, false)
            .background(.black)
            .environment(\.colorScheme, .dark))
        renderer.scale = 2
        
        #expect(try brightestLuminance(of: #require(renderer.cgImage)) > 0.8)
    }
    
    @Test(arguments: [true, false])
    func aGifDrawnAgainComesStraightFromTheMemoryCache(isPlaying: Bool) async throws {
        let gif = try RedrawnGif(StickerPreviewImages.animatedSticker(0)?.kf.gifRepresentation())
        // Another view can have cached the same address as a still picture.
        try await ImageCache.default.store(UIImage(cgImage: StickerPreviewImages.sticker(0)), forKey: gif.url.absoluteString, toDisk: false)
        let firstWindow = try host(gif.environment(\.playsAnimatedImages, isPlaying))
        defer { firstWindow.isHidden = true }
        try await waitUntil(firstWindow) { !gif.images.values.isEmpty && AnimatedImageProcessor.cachedImage(for: gif.url) != nil }
        gif.placeholders.values = []
        
        let secondWindow = try host(gif.environment(\.playsAnimatedImages, isPlaying))
        defer { secondWindow.isHidden = true }
        
        #expect(gif.placeholders.values.isEmpty)
        if isPlaying {
            let imageView = try await animatedImageView(in: secondWindow)
            try await waitUntil(secondWindow) { imageView.image?.kf.frameSource?.frameCount == 2 }
        }
        #expect(gif.mediaLoader.loadMediaContentForSourceCallsCount == 1)
    }
    
    @Test
    func aGifWithASingleFrameAlsoComesFromTheMemoryCache() async throws {
        let gif = try RedrawnGif(StickerPreviewImages.pngData(0))
        await AnimatedImageProcessor.cache(StickerPreviewImages.pngData(0), for: gif.url)
        
        let window = try host(gif)
        defer { window.isHidden = true }
        
        #expect(gif.placeholders.values.isEmpty)
        #expect(!gif.images.values.isEmpty)
        #expect(!gif.mediaLoader.loadMediaContentForSourceCalled)
    }
    
    @Test
    func aGifOnScreenStaysWhenTheMemoryCacheDropsIt() async throws {
        let gif = try RedrawnGif(Self.animatedWebP)
        try await AnimatedImageProcessor.cache(#require(Self.animatedWebP), for: gif.url)
        let window = try host(gif)
        defer { window.isHidden = true }
        let imageView = try await animatedImageView(in: window)
        try await waitUntil(window) { imageView.image != nil }
        
        ImageCache.default.clearMemoryCache()
        gif.images.values = []
        gif.redraw.count += 1
        try await waitUntil(window) { !gif.images.values.isEmpty || !gif.placeholders.values.isEmpty }
        
        #expect(gif.placeholders.values.isEmpty)
        let redrawnImageView = try await animatedImageView(in: window)
        #expect(redrawnImageView.image?.kf.frameSource?.frameCount == 2)
    }
    
    @Test
    func framesAreDecodedNoLargerThanTheyAreDrawn() throws {
        let frames = try frameSource(of: #require(Self.animatedWebP))
        
        let scaled = try #require(frames.frame(at: 1, maxSize: CGSize(width: 16, height: 16)))
        #expect(CGSize(width: scaled.width, height: scaled.height) == CGSize(width: 16, height: 8))
        // The second frame is transparent on the left and has its picture on the right.
        #expect(try alpha(of: scaled, x: 2, y: 4) == 0)
        #expect(try alpha(of: scaled, x: 12, y: 4) == 255)
        #expect(abs(frames.duration(at: 0) - 0.2) < 0.001)
        #expect(abs(frames.duration(at: 1) - 0.05) < 0.001)
        
        for maxSize in [nil, CGSize.zero, CGSize(width: 64, height: 32), CGSize(width: 500, height: 500)] {
            #expect(frames.frame(at: 1, maxSize: maxSize)?.width == 64)
        }
    }
    
    @Test
    func aTallGifStaysTallWhenItsFramesAreScaledDown() throws {
        let url = try #require(Bundle(for: Self.self).url(forResource: "test_animated_image.gif", withExtension: nil))
        let frames = try frameSource(of: Data(contentsOf: url))
        
        let scaled = try #require(frames.frame(at: 2, maxSize: CGSize(width: 100, height: 100)))
        
        #expect(CGSize(width: scaled.width, height: scaled.height) == CGSize(width: 70, height: 100))
        #expect(frames.frame(at: 2)?.height == 472)
    }
    
    // MARK: - Helpers
    
    /// Two 64 x 32 frames, a red diamond on the left for 200 ms and a blue one on the right for 50 ms, on a transparent background.
    private static let animatedWebP = Data(base64Encoded: "UklGRgwBAABXRUJQVlA4WAoAAAASAAAAPwAAHwAAQU5JTQYAAAD/////AABBTk1GbAAAAAEAAAEAABsAABsAAMgAAANWUDhMVAAAAC8bwAYQDxDzH/MfDEaR" +
        "bEeZrBwjASngDKQhJRJyZB8bEf0PAFagAyPAmeCd4G/gzO7C4UZXhoZT06vTr+3V6dQ0NHTlcGN3AWf4G7wTnAlGgA6sAEFOTUZsAAAAEQAAAQAAGwAAGwAA" +
        "MgAAAFZQOExUAAAALxvABhAPEDH/8x8MRpFsR5msHCMBKeAMpCElEnJkHxsR/Q8AVqADI8CZ4J3gb+DM7sLhRleGhlPTq9Ov7dXp1DQ0dOVwY3cBZ/gbvBOc" +
        "CUaADqwA")
    
    private func frameSource(of data: Data) throws -> any ImageFrameSource {
        let image = try #require(AnimatedImageProcessor().process(item: .data(data), options: KingfisherParsedOptionsInfo(nil)))
        return try #require(image.kf.frameSource)
    }
    
    private func alpha(of cgImage: CGImage, x: Int, y: Int) throws -> UInt8 {
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels[(y * width + x) * 4 + 3]
    }
    
    private func brightestLuminance(of cgImage: CGImage) throws -> Double {
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: pixels.count, by: 4).map { index in
            (0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])) / 255
        }.max() ?? 0
    }
    
    private func timelineGif(named name: String, rendered: AutoplayProbe.Recorder) throws -> some View {
        let data = StickerPreviewImages.pngData(0)
        let mediaProvider = MediaProviderMock(.init())
        mediaProvider.imageFromSourceSizeClosure = { _, _ in nil }
        mediaProvider.loadImageDataFromSourceClosure = { _ in .success(data) }
        let mediaSource = try MediaSourceProxy(url: #require(URL(string: "mxc://gua.test/\(name)")), mimeType: "image/gif")
        
        return LoadableImage(mediaSource: mediaSource, isAnimated: true, mediaProvider: mediaProvider) { image in
            rendered.values.append(true)
            return image
        } placeholder: {
            Color.clear
        }
        .frame(width: 100, height: 100)
    }
    
    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }
    
    private func waitUntil(_ window: UIWindow, _ condition: () -> Bool) async throws {
        var attempts = 0
        while !condition(), attempts < 100 {
            attempts += 1
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
        }
        #expect(condition())
    }
    
    private func animatedImageView(in window: UIWindow) async throws -> AnimatedImageView {
        var imageViews = animatedImageViews(in: window)
        try await waitUntil(window) {
            imageViews = animatedImageViews(in: window)
            return !imageViews.isEmpty
        }
        return try #require(imageViews.first)
    }
    
    private func animatedImageViews(in view: UIView) -> [AnimatedImageView] {
        let nested = view.subviews.flatMap(animatedImageViews)
        guard let imageView = view as? AnimatedImageView else { return nested }
        return [imageView] + nested
    }
}

@MainActor @Observable
private final class SentImageModel {
    var mediaSource: MediaSourceProxy
    
    init(mediaSource: MediaSourceProxy) {
        self.mediaSource = mediaSource
    }
}

/// A picture of the timeline, which stays the same view when its message gets a new address.
private struct SentImage: View {
    let model: SentImageModel
    let mediaProvider: MediaProviderProtocol
    
    var body: some View {
        LoadableImage(mediaSource: model.mediaSource, isAnimated: true, mediaType: .timelineItem(uniqueID: .init("sent")), mediaProvider: mediaProvider) {
            Color.clear
        }
        .environment(\.playsAnimatedImages, true)
        .frame(width: 100, height: 100)
    }
}

private struct AutoplayProbe: View {
    @Environment(\.playsAnimatedImages) private var playsAnimatedImages
    
    let recorder = Recorder()
    
    var body: some View {
        recorder.values.append(playsAnimatedImages)
        return Color.clear
    }
    
    final class Recorder {
        var values: [Bool] = []
    }
}

/// A GIF of the timeline that is loaded through the app's own media provider.
private struct RedrawnGif: View {
    let url: URL
    let mediaLoader = MediaLoaderMock()
    let images = AutoplayProbe.Recorder()
    let placeholders = AutoplayProbe.Recorder()
    let redraw = Redraw()
    
    init(_ data: Data?) throws {
        url = try #require(URL(string: "mxc://gua.test/\(UUID().uuidString)"))
        mediaLoader.loadMediaContentForSourceReturnValue = try #require(data)
    }
    
    var body: some View {
        if let mediaSource = try? MediaSourceProxy(url: url, mimeType: "image/gif") {
            LoadableImage(mediaSource: mediaSource,
                          isAnimated: true,
                          mediaType: .timelineItem(uniqueID: .init("gif")),
                          size: CGSize(width: redraw.count, height: 1),
                          mediaProvider: MediaProvider(mediaLoader: mediaLoader, imageCache: .default, homeserverReachabilityPublisher: nil)) { image in
                images.values.append(true)
                return image
            } placeholder: {
                placeholders.values.append(true)
                return Color.clear
            }
            .frame(width: 100, height: 100)
        }
    }
    
    @Observable
    final class Redraw {
        var count = 0
    }
}
