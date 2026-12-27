//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Metal
import SwiftUI
import Testing

final class LiveThumbnailTests {
    private static let viewport = CGRect(x: 0, y: 100, width: 400, height: 700)
    
    private let windows = TestWindows()
    
    @Test(arguments: [(1.0, true), (0.5, true), (0.49, false), (0, false)] as [(CGFloat, Bool)])
    func onlyTilesAtLeastHalfVisibleAnimate(visibleShare: CGFloat, animates: Bool) {
        #expect(!animatedIndices([placement(x: 10, y: 300, visibleShare: visibleShare)]).isEmpty == animates)
    }
    
    @Test
    func aTileWithoutASizeNeverAnimates() {
        #expect(animatedIndices([placement(x: 10, y: 300, size: .zero)]).isEmpty)
    }
    
    @Test
    func theTilesNearestTheMiddleComeFirst() {
        let placements = [placement(x: 10, y: 110), placement(x: 158, y: 380), placement(x: 10, y: 380), placement(x: 158, y: 110)]
        #expect(animatedIndices(placements) == [1, 2, 3, 0])
    }
    
    @Test
    func tilesAtTheSameDistanceKeepTheGallerysOrder() {
        // The four corners of a square around the middle, the last two out of order.
        let placements = [placement(x: 58, y: 275.5), placement(x: 258, y: 275.5), placement(x: 258, y: 475.5), placement(x: 58, y: 475.5)]
        #expect(animatedIndices(placements) == [0, 1, 3, 2])
        #expect(animatedIndices(placements, isRightToLeft: true) == [1, 0, 2, 3])
        
        let offByARoundingError = [placement(x: 57.9999999, y: 275.5), placement(x: 258, y: 275.5)]
        #expect(animatedIndices(offByARoundingError) == [0, 1])
    }
    
    @Test
    func theCapCountsTilesAndDropsTheFarthest() {
        #expect(LiveThumbnailPlacement.maximumAnimatedTiles == 16)
        
        let column = (0..<20).map { placement(x: 158, y: 100 + CGFloat($0) * 35) }
        let indices = animatedIndices(column)
        #expect(indices.count == 16)
        #expect(Set(indices).isDisjoint(with: 16...19))
    }
    
    @Test
    func slowThumbnailsLeaveTheChatMoving() {
        let conditions = LiveWallpaperConditions()
        conditions.reportSlowThumbnails()
        conditions.reportSlowThumbnails()
        
        #expect(conditions.thumbnailPolicy(isCovered: false, reducesMotion: false).motion == .still)
        #expect(!conditions.hasSlowFrames)
        #expect(!conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).hasSlowFrames)
    }
    
    @Test
    func aTileThatSkipsATickKeepsTheSpeed() {
        var clock = LiveThumbnailUIView(artwork: .silk, thumbnails: makeThumbnails(), plate: nil).clock
        // Every other tick of the shared link, as a tick is skipped while the last one is still drawing.
        let interval = 2 / Double(LiveThumbnails.framesPerSecond)
        for tick in 0...45 {
            clock.advance(to: 100 + Double(tick) * interval)
        }
        #expect(abs(Double(clock.time(at: 106)) - (clock.stillTime + 6)) < 0.001)
    }
    
    @Test
    func aSlowChatStopsTheThumbnailsToo() {
        let conditions = LiveWallpaperConditions()
        conditions.reportSlowFrames()
        #expect(conditions.thumbnailPolicy(isCovered: false, reducesMotion: false).motion == .still)
        #expect(conditions.thumbnailQuality == .full)
    }
    
    @Test
    func thumbnailsFollowTheChatsPolicy() {
        let conditions = LiveWallpaperConditions()
        let policy = conditions.thumbnailPolicy(isCovered: false, reducesMotion: false)
        #expect(policy == conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false))
        #expect(conditions.thumbnailPolicy(isCovered: false, reducesMotion: true).motion == .still)
        #expect(conditions.thumbnailPolicy(isCovered: true, reducesMotion: false).isCovered)
    }
    
    @Test(arguments: [(0.008, false), (0.0081, true)])
    func thumbnailsAreSlowOverEightMillisecondsATick(gpuTime: TimeInterval, isSlow: Bool) {
        let conditions = LiveWallpaperConditions()
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        for tick in 0..<9 {
            thumbnails.recordTick(gpuTime: gpuTime, endingAt: Double(tick) / 15)
        }
        #expect(conditions.thumbnailQuality == .full)
        
        thumbnails.recordTick(gpuTime: gpuTime, endingAt: 9.0 / 15)
        #expect(conditions.thumbnailQuality == (isSlow ? .half : .full))
        #expect(!conditions.hasSlowFrames)
    }
    
    @Test(arguments: [(0.004, LiveThumbnailQuality.half), (0.009, .still)])
    func slowThumbnailsDropToHalfResolutionBeforeTheyGoStill(gpuTimeAtHalf: TimeInterval, quality: LiveThumbnailQuality) {
        let conditions = LiveWallpaperConditions()
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        for tick in 0..<10 {
            thumbnails.recordTick(gpuTime: 0.02, endingAt: Double(tick) / 15)
        }
        #expect(conditions.thumbnailQuality == .half)
        #expect(conditions.thumbnailPolicy(isCovered: false, reducesMotion: false).motion == .animating)
        
        // Ticks that were drawn before the drop no longer count.
        for tick in 10..<20 {
            thumbnails.recordTick(gpuTime: 0.02, endingAt: Double(tick) / 15)
        }
        #expect(conditions.thumbnailQuality == .half)
        
        thumbnails.tick(at: 20.0 / 15)
        for tick in 20..<29 {
            thumbnails.recordTick(gpuTime: gpuTimeAtHalf, endingAt: Double(tick) / 15)
        }
        #expect(conditions.thumbnailQuality == .half)
        thumbnails.recordTick(gpuTime: gpuTimeAtHalf, endingAt: 29.0 / 15)
        #expect(conditions.thumbnailQuality == quality)
    }
    
    @Test
    func anotherScreensSlowThumbnailsNeverCostTwoSteps() {
        let conditions = LiveWallpaperConditions()
        let first = LiveThumbnails(isEnabled: true, conditions: conditions)
        let second = LiveThumbnails(isEnabled: true, conditions: conditions)
        for tick in 0..<10 {
            second.recordTick(gpuTime: 0.02, endingAt: Double(tick) / 15)
            first.recordTick(gpuTime: 0.02, endingAt: Double(tick) / 15)
        }
        #expect(conditions.thumbnailQuality == .half)
        
        first.tick(at: 10.0 / 15)
        first.recordTick(gpuTime: 0.02, endingAt: 10.0 / 15)
        #expect(conditions.thumbnailQuality == .half)
    }
    
    @Test
    func onlyLiveArtworksThatCanDrawGetALiveView() {
        let conditions = LiveWallpaperConditions()
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        #expect(!thumbnails.canAnimate(.silk))
        
        thumbnails.policy = WallpaperMotionPolicy()
        #expect(thumbnails.canAnimate(.silk))
        #expect(!thumbnails.canAnimate(.palmCoast))
        
        thumbnails.policy = WallpaperMotionPolicy(isCovered: true)
        #expect(thumbnails.canAnimate(.silk))
        
        conditions.reportUnavailable(.silk)
        #expect(!thumbnails.canAnimate(.silk))
        #expect(thumbnails.canAnimate(.ipe))
        
        thumbnails.policy = WallpaperMotionPolicy(reducesMotion: true)
        #expect(!thumbnails.canAnimate(.ipe))
    }
    
    @Test
    func snapshotsAndPreviewsShowTheStills() {
        let thumbnails = LiveThumbnails()
        thumbnails.policy = WallpaperMotionPolicy()
        #expect(!thumbnails.canAnimate(.silk))
    }
    
    @Test
    func onlyTilesInsideTheGalleryGetALiveView() async throws {
        let thumbnails = makeThumbnails()
        thumbnails.policy = WallpaperMotionPolicy()
        let window = try windows.show(UIHostingController(rootView: HStack(spacing: 0) {
            ChatBackgroundView(background: .art(.silk), mediaProvider: nil)
                .environment(\.liveThumbnails, thumbnails)
            ChatBackgroundView(background: .art(.palmCoast), mediaProvider: nil)
                .environment(\.liveThumbnails, thumbnails)
            ChatBackgroundView(background: .art(.silk), mediaProvider: nil)
        }))
        
        try await waitUntil { window.liveTiles.count == 1 }
        
        thumbnails.policy = WallpaperMotionPolicy(reducesMotion: true)
        try await waitUntil { window.liveTiles.isEmpty }
        #expect(thumbnails.link == nil)
    }
    
    @Test
    func theGallerysRowsAndThePickersGridAnimateButNotTheRoundButton() async throws {
        let viewModel = ChatThemeScreen_Previews.makeViewModel(theme: ChatTheme(wallpaper: .art(.glassDrops), bubbles: ChatArtwork.glassDrops.bubbles))
        let gallery = try windows.show(UIHostingController(rootView: ChatThemeScreen(context: viewModel.context, liveThumbnails: makeThumbnails())))
        try await waitUntil { gallery.liveTiles.count > 3 }
        // The round button is in the same list but in no row of tiles.
        #expect(gallery.liveTiles.count { $0.scrollViewCount == 2 } == gallery.liveTiles.count)
        
        let picker = try windows.show(UIHostingController(rootView: ChatWallpaperPicker(context: viewModel.context, liveThumbnails: makeThumbnails())))
        try await waitUntil { picker.liveTiles.count == ChatArtwork.artworks(in: .live).count }
    }
    
    @Test(arguments: [true, false])
    func theScreenReportsACallThatCoversIt(isHiddenByOverlay: Bool) async throws {
        let thumbnails = makeThumbnails()
        try windows.show(UIHostingController(rootView: Color.clear.drivesLiveThumbnails(thumbnails).environment(\.isChatHiddenByOverlay, isHiddenByOverlay)))
        
        let policy = thumbnails.conditions.thumbnailPolicy(isCovered: isHiddenByOverlay, reducesMotion: UIAccessibility.isReduceMotionEnabled)
        try await waitUntil { thumbnails.policy == policy }
    }
    
    @Test
    func aCallNeverCoversThePicker() async throws {
        let thumbnails = makeThumbnails()
        let picker = ChatWallpaperPicker(context: ChatThemeScreen_Previews.makeViewModel(theme: .stock).context, liveThumbnails: thumbnails)
        try windows.show(UIHostingController(rootView: picker.environment(\.isChatHiddenByOverlay, true)))
        
        try await waitUntil { thumbnails.policy.isRendererAvailable }
        #expect(!thumbnails.policy.isCovered)
    }
    
    @Test
    func aTileIsMeasuredInsideItsRowAndBelowTheBar() throws {
        let gallery = try showGallery(tileCount: 4, barHeight: 80)
        #expect(gallery.tiles[0].placement.visibleFrame.size == CGSize(width: 84, height: 149))
        #expect(try gallery.tiles[0].placement.viewport.minY == 80 + #require(gallery.window).safeAreaInsets.top)
        
        // The row cuts off all but 44 points of the third tile, and the fourth is past its end.
        #expect(gallery.tiles[2].placement.visibleFrame.width == 44)
        #expect(gallery.tiles[3].placement.visibleFrame.isEmpty)
        
        gallery.list.contentOffset.y += 100
        #expect(gallery.tiles[0].placement.visibleFrame.height == 49)
        
        gallery.row.isHidden = true
        #expect(gallery.tiles[0].placement.visibleFrame.isEmpty)
    }
    
    @Test
    func tilesStartOneAtATimeAndOnlyWhileNothingScrolls() throws {
        let gallery = try showGallery(tileCount: 2)
        
        for tick in 0..<5 {
            gallery.list.contentOffset.y += 1
            gallery.thumbnails.tick(at: Double(tick) / 15)
            #expect(gallery.tiles.count { !$0.isStopped } == 0)
        }
        
        gallery.thumbnails.tick(at: 5.0 / 15)
        #expect(gallery.tiles.count { !$0.isStopped } == 1)
        gallery.thumbnails.tick(at: 6.0 / 15)
        #expect(gallery.tiles.count { !$0.isStopped } == 1)
    }
    
    @Test
    func nothingStartsWhileAFingerScrollsAnotherRow() throws {
        let gallery = try showGallery(tileCount: 1)
        run(.tracking, for: 0.5)
        #expect(gallery.tiles[0].isStopped)
        run(.default, for: 0.5)
        #expect(!gallery.tiles[0].isStopped)
    }
    
    @Test
    func nothingStartsWhileAnotherScreenOrACallCoversTheGallery() throws {
        let gallery = try showGallery(tileCount: 1)
        gallery.thumbnails.policy = WallpaperMotionPolicy(isCovered: true)
        gallery.thumbnails.tick(at: 0)
        gallery.thumbnails.tick(at: 0.1)
        #expect(gallery.tiles[0].isStopped)
        
        gallery.thumbnails.policy = WallpaperMotionPolicy()
        gallery.controller.present(UIViewController(), animated: false)
        gallery.thumbnails.tick(at: 0.2)
        gallery.thumbnails.tick(at: 0.3)
        #expect(gallery.tiles[0].isStopped)
    }
    
    @Test
    func thumbnailsTickFifteenTimesASecondWhileATileIsShown() throws {
        let gallery = try showGallery(tileCount: 2)
        #expect(gallery.thumbnails.link?.preferredFrameRateRange == CAFrameRateRange(minimum: 15, maximum: 15, preferred: 15))
        
        gallery.tiles[0].removeFromSuperview()
        #expect(gallery.thumbnails.link != nil)
        gallery.tiles[1].removeFromSuperview()
        #expect(gallery.thumbnails.link == nil)
    }
    
    @Test
    func shadersCompileOneAtATimeWithTheChatAheadOfTheTiles() async throws {
        let compiler = PausedCompiler()
        let conditions = LiveWallpaperConditions()
        let pipelines = LiveWallpaperPipelines(conditions: conditions, compile: compiler.compile)
        
        let requests: [(ChatArtwork, Bool)] = [(.silk, false), (.ipe, false), (.lagoon, false), (.boreal, true), (.lagoon, true), (.ipe, false)]
        for (artwork, isUrgent) in requests {
            Task { await pipelines.pipeline(for: artwork, isUrgent: isUrgent) }
            await Task.yield()
        }
        
        let expected: [ChatArtwork] = [.silk, .lagoon, .boreal, .ipe]
        for count in 1...expected.count {
            try await waitUntil { compiler.started.count == count }
            #expect(compiler.started == Array(expected.prefix(count)))
            compiler.failCurrent()
        }
        
        try await waitUntil { conditions.unavailableArtworks == Set(expected) }
        #expect(await pipelines.pipeline(for: .silk) == nil)
        #expect(compiler.started == expected)
    }
    
    private func animatedIndices(_ placements: [LiveThumbnailPlacement], isRightToLeft: Bool = false) -> [Int] {
        LiveThumbnailPlacement.animatedIndices(of: placements, isRightToLeft: isRightToLeft)
    }
    
    private func placement(x: CGFloat, y: CGFloat, size: CGSize = CGSize(width: 84, height: 149), visibleShare: CGFloat = 1) -> LiveThumbnailPlacement {
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let visibleFrame = CGRect(x: x, y: y, width: size.width, height: size.height * visibleShare)
        return LiveThumbnailPlacement(frame: frame, visibleFrame: visibleFrame, viewport: Self.viewport)
    }
    
    private func makeThumbnails() -> LiveThumbnails {
        LiveThumbnails(isEnabled: true, conditions: LiveWallpaperConditions())
    }
    
    /// The main run loop is in the tracking mode while a finger scrolls.
    private func run(_ mode: RunLoop.Mode, for duration: TimeInterval) {
        let end = Date(timeIntervalSinceNow: duration)
        while Date() < end {
            RunLoop.main.run(mode: mode, before: end)
        }
    }
    
    private func showGallery(tileCount: Int, barHeight: CGFloat = 0) throws -> TestGallery {
        let gallery = TestGallery(tileCount: tileCount, barHeight: barHeight, thumbnails: makeThumbnails()) { thumbnails in
            LiveThumbnailUIView(artwork: .silk, thumbnails: thumbnails, plate: nil, pipelines: LiveWallpaperPipelines(conditions: LiveWallpaperConditions()) { _ in
                throw CancellationError()
            })
        }
        try windows.show(gallery.controller)
        return gallery
    }
}

@Suite(.enabled(if: LiveWallpaperShader.device != nil, "The simulator has no Metal device, so the live wallpapers can't be drawn."))
final class LiveThumbnailDrawingTests {
    private let windows = TestWindows()
    
    @Test
    func tilesMoveUntilTheyLeaveTheScreenAndThenHoldNothing() async throws {
        let gallery = try showGallery(artworks: [.silk, .ipe])
        try await waitUntil { gallery.tiles.allSatisfy { $0.surface?.alpha == 1 } }
        #expect(gallery.tiles.count { $0.isReady } == 2)
        
        let surface = try #require(gallery.tiles[0].surface)
        // A slow simulator may already have dropped to half, which the tiles take on with a tick.
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        // Over the still's whole rect, which is taller than the tile.
        let layout = LiveWallpaperLayout(artwork: .silk,
                                         viewSize: CGSize(width: 84, height: 149),
                                         displayScale: surface.traitCollection.displayScale,
                                         resolution: gallery.thumbnails.conditions.thumbnailQuality.resolution)
        #expect((surface.layer as? CAMetalLayer)?.drawableSize == layout.drawableSize)
        #expect(surface.frame == layout.rect)
        
        gallery.list.contentOffset.y += 600
        try await waitUntil { gallery.tiles.allSatisfy(\.isStopped) }
        #expect(gallery.tiles.allSatisfy { $0.surface == nil && !$0.isReady })
        #expect(gallery.thumbnails.link?.isPaused == true)
    }
    
    @Test
    func aMovingTileGoesOnAtHalfResolutionAfterSlowFrames() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        try await waitUntil { tile.surface?.alpha == 1 }
        
        let surface = try #require(tile.surface)
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        if gallery.thumbnails.conditions.thumbnailQuality == .full {
            #expect((surface.layer as? CAMetalLayer)?.drawableSize.width == (84 * surface.traitCollection.displayScale).rounded())
            gallery.thumbnails.conditions.reportSlowThumbnails()
        }
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        #expect((surface.layer as? CAMetalLayer)?.drawableSize.width == (42 * surface.traitCollection.displayScale).rounded())
        #expect(tile.surface === surface && surface.alpha == 1)
        
        // Only a drawn frame starts a paused clock again.
        tile.pause(at: CACurrentMediaTime())
        let held = tile.clock.time(at: CACurrentMediaTime())
        try await waitUntil { tile.clock.time(at: CACurrentMediaTime()) > held }
    }
    
    @Test
    func aTileFadesThroughItsStillWhereItsTimeRestarts() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        try await waitUntil { tile.surface?.alpha == 1 }
        
        tile.clock = LiveWallpaperClock(stillTime: LiveWallpaperClock.period - 0.9)
        try await waitUntil { (tile.surface?.alpha ?? 1) < 1 }
        try await waitUntil { tile.surface?.alpha == 1 }
        #expect(tile.clock.time(at: CACurrentMediaTime()) < 60)
    }
    
    @Test
    func aTileLessThanHalfVisibleHoldsItsFrame() async throws {
        let gallery = try showGallery(artworks: [.silk])
        try await waitUntil { gallery.tiles[0].surface?.alpha == 1 }
        
        gallery.list.contentOffset.y += 100
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        let held = gallery.tiles[0].clock.time(at: CACurrentMediaTime())
        #expect(gallery.tiles[0].surface?.alpha == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(gallery.tiles[0].clock.time(at: CACurrentMediaTime()) == held)
        #expect(gallery.thumbnails.link?.isPaused == true)
    }
    
    @Test
    func aCoveredGalleryHoldsItsFramesAndGoesOnFromThem() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        try await waitUntil { tile.surface?.alpha == 1 }
        
        gallery.controller.present(UIViewController(), animated: false)
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        let held = tile.clock.time(at: CACurrentMediaTime())
        try await Task.sleep(for: .seconds(1))
        #expect(gallery.thumbnails.link?.isPaused == true)
        #expect(tile.surface?.alpha == 1)
        #expect(tile.clock.time(at: CACurrentMediaTime()) == held)
        
        gallery.controller.dismiss(animated: false)
        try await waitUntil { tile.clock.time(at: CACurrentMediaTime()) > held }
        #expect(tile.clock.time(at: CACurrentMediaTime()) < held + 0.9)
        #expect(gallery.thumbnails.link?.isPaused == false)
    }
    
    @Test
    func anInactiveScenePausesTheLinkUntilItIsActiveAgain() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        let link = try #require(gallery.thumbnails.link)
        let scene = gallery.window?.windowScene
        try await waitUntil { tile.surface?.alpha == 1 }
        
        // Also the first step into the background.
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        try await waitUntil { link.isPaused }
        let held = tile.clock.time(at: CACurrentMediaTime())
        try await Task.sleep(for: .milliseconds(500))
        #expect(link.isPaused)
        #expect(tile.clock.time(at: CACurrentMediaTime()) == held)
        
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        #expect(!link.isPaused)
        try await waitUntil { tile.clock.time(at: CACurrentMediaTime()) > held }
    }
    
    @Test
    func reduceMotionTakesTheGallerysTilesAndLinkAwayUntilItIsOff() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: LiveWallpaperConditions())
        let viewModel = ChatThemeScreen_Previews.makeViewModel(theme: ChatTheme(wallpaper: .art(.glassDrops), bubbles: ChatArtwork.glassDrops.bubbles))
        let screen = ChatThemeScreen(context: viewModel.context, liveThumbnails: thumbnails)
        // The public `accessibilityReduceMotion` can't be set.
        let controller = UIHostingController(rootView: screen.environment(\._accessibilityReduceMotion, false))
        let gallery = try windows.show(controller)
        try await waitUntil { gallery.liveTiles.contains { $0.surface?.alpha == 1 } }
        let tiles = gallery.liveTiles
        
        controller.rootView = screen.environment(\._accessibilityReduceMotion, true)
        try await waitUntil { gallery.liveTiles.isEmpty }
        #expect(thumbnails.link == nil)
        #expect(tiles.allSatisfy { $0.isStopped && $0.surface == nil })
        
        controller.rootView = screen.environment(\._accessibilityReduceMotion, false)
        try await waitUntil { gallery.liveTiles.contains { $0.surface?.alpha == 1 } }
        #expect(thumbnails.link?.isPaused == false)
    }
    
    @Test
    func timeWithoutTicksIsNotCounted() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        try await waitUntil { tile.surface?.alpha == 1 }
        
        let now = CACurrentMediaTime()
        gallery.thumbnails.tick(at: now)
        let time = tile.clock.time(at: now)
        gallery.thumbnails.tick(at: now + 100)
        #expect(tile.clock.time(at: now + 100) == time)
    }
    
    @Test
    func theOtherAppearanceShowsItsStillThenStartsOver() async throws {
        let gallery = try showGallery(artworks: [.ipe])
        let tile = gallery.tiles[0]
        let stillTime = try #require(ChatArtwork.ipe.stillTime.map(Float.init))
        try await waitUntil { tile.surface?.alpha == 1 && tile.clock.time(at: CACurrentMediaTime()) > stillTime + 0.2 }
        
        let lightSurface = tile.surface
        tile.isDark = true
        #expect(lightSurface?.isHidden == true)
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        #expect(lightSurface?.superview == nil && tile.surface?.alpha == 0)
        #expect(tile.clock.time(at: CACurrentMediaTime()) == stillTime)
        try await waitUntil { tile.surface?.alpha == 1 && tile.surface?.isHidden == false }
    }
    
    @Test
    func anAppearanceSwitchedBackWhilePausedKeepsTheFrame() async throws {
        let gallery = try showGallery(artworks: [.silk])
        let tile = gallery.tiles[0]
        try await waitUntil { tile.surface?.alpha == 1 }
        let surface = tile.surface
        
        gallery.thumbnails.policy = WallpaperMotionPolicy(isAppActive: false)
        gallery.thumbnails.tick(at: CACurrentMediaTime())
        let held = tile.clock.time(at: CACurrentMediaTime())
        tile.isDark = true
        tile.isDark = false
        #expect(tile.surface === surface && surface?.isHidden == false && surface?.alpha == 1)
        #expect(tile.clock.time(at: CACurrentMediaTime()) == held)
    }
    
    private func showGallery(artworks: [ChatArtwork]) throws -> TestGallery {
        var remaining = artworks[...]
        let gallery = TestGallery(tileCount: artworks.count, barHeight: 0, thumbnails: LiveThumbnails(isEnabled: true, conditions: LiveWallpaperConditions())) { thumbnails in
            LiveThumbnailUIView(artwork: remaining.removeFirst(), thumbnails: thumbnails, plate: nil)
        }
        try windows.show(gallery.controller)
        return gallery
    }
}

/// A vertical list under a bar with one horizontal row of tiles, as the theme screen lays them out. The row starts 10 points
/// in and shows two tiles and 44 points of the third.
private final class TestGallery {
    let thumbnails: LiveThumbnails
    let controller = UIViewController()
    let list = UIScrollView()
    let row = UIScrollView()
    let tiles: [LiveThumbnailUIView]
    
    var window: UIWindow? {
        list.window
    }
    
    init(tileCount: Int, barHeight: CGFloat, thumbnails: LiveThumbnails, makeTile: (LiveThumbnails) -> LiveThumbnailUIView) {
        self.thumbnails = thumbnails
        thumbnails.policy = WallpaperMotionPolicy()
        tiles = (0..<tileCount).map { _ in makeTile(thumbnails) }
        
        controller.additionalSafeAreaInsets.top = barHeight
        list.frame = controller.view.bounds
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.contentSize = CGSize(width: 300, height: 3000)
        controller.view.addSubview(list)
        row.frame = CGRect(x: 10, y: 0, width: 236, height: 149)
        list.addSubview(row)
        for (index, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: CGFloat(index) * 96, y: 0, width: 84, height: 149)
            row.addSubview(tile)
        }
    }
}

/// Runs each compile only as far as the test lets it, then fails it.
private final class PausedCompiler {
    private(set) var started: [ChatArtwork] = []
    private var current: CheckedContinuation<Void, Never>?
    
    func compile(_ artwork: ChatArtwork) async throws -> MTLRenderPipelineState {
        started.append(artwork)
        await withCheckedContinuation { current = $0 }
        throw CancellationError()
    }
    
    func failCurrent() {
        current?.resume()
        current = nil
    }
}
