//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Metal
import SwiftUI

extension EnvironmentValues {
    /// Set only on the gallery's rows and the wallpaper picker's grid; elsewhere a small live artwork shows its still.
    @Entry var liveThumbnails: LiveThumbnails?
}

extension View {
    /// Goes on the screen that holds the tiles, so the motion policy is read once for all of them.
    func drivesLiveThumbnails(_ thumbnails: LiveThumbnails) -> some View {
        modifier(LiveThumbnailsPolicyModifier(thumbnails: thumbnails))
    }
}

private struct LiveThumbnailsPolicyModifier: ViewModifier {
    let thumbnails: LiveThumbnails
    
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.isChatHiddenByOverlay) private var isHiddenByOverlay
    
    func body(content: Content) -> some View {
        content
            .onChange(of: thumbnails.conditions.thumbnailPolicy(isCovered: isHiddenByOverlay, reducesMotion: reducesMotion), initial: true) { _, policy in
                thumbnails.policy = policy
            }
    }
}

/// Where a live tile is in its window.
nonisolated struct LiveThumbnailPlacement: Equatable {
    static let minimumVisibleShare = 0.5
    /// Counts tiles, not artworks, and is more than a phone's screen holds.
    static let maximumAnimatedTiles = 16
    
    let frame: CGRect
    /// What scroll views, bars and other clipping leave of `frame`.
    let visibleFrame: CGRect
    /// The visible rect of the outermost scroll view.
    let viewport: CGRect
    
    private var isHalfVisible: Bool {
        let area = frame.width * frame.height
        return area > 0 && visibleFrame.width * visibleFrame.height >= area * Self.minimumVisibleShare
    }
    
    /// The indices of the tiles that animate, nearest the middle of the viewport first, then in reading order.
    static func animatedIndices(of placements: [LiveThumbnailPlacement], isRightToLeft: Bool) -> [Int] {
        let ranks = placements.map { $0.rank(isRightToLeft: isRightToLeft) }
        let candidates = placements.indices.filter { placements[$0].isHalfVisible }
        return Array(candidates.sorted { ranks[$0].lexicographicallyPrecedes(ranks[$1]) }.prefix(maximumAnimatedTiles))
    }
    
    /// Whole points, so rounding errors never part two tiles at the same distance.
    private func rank(isRightToLeft: Bool) -> [CGFloat] {
        let distance = hypot(frame.midX - viewport.midX, frame.midY - viewport.midY)
        return [distance.rounded(), frame.minY.rounded(), isRightToLeft ? -frame.midX : frame.midX]
    }
}

/// Animates one screen's live tiles. They share one display link and one command buffer, so a tick's cost is a single number.
@Observable
final class LiveThumbnails {
    static let framesPerSecond = 15
    /// After a longer gap the link was suspended, and the tiles' clocks must not count it.
    private static let longestTick: TimeInterval = 0.5
    
    /// Still until the screen reports its own.
    var policy = WallpaperMotionPolicy(isRendererAvailable: false) {
        didSet {
            if policy != oldValue {
                resumeLink()
            }
        }
    }
    
    let conditions: LiveWallpaperConditions
    @ObservationIgnored private let isEnabled: Bool
    @ObservationIgnored private var tiles: [LiveThumbnailUIView] = []
    /// Paused by a tick that finds no tile to draw.
    @ObservationIgnored private(set) var link: CADisplayLink?
    /// Runs while the link is paused only by what posts no notification: presentations, hidden windows and scrolling.
    @ObservationIgnored private var drawableTileCheck: Timer?
    /// Kept from the scene's notifications, which also resume the link.
    @ObservationIgnored private var isSceneActive = false
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var lastTick: TimeInterval?
    @ObservationIgnored private var lastPlacements: [LiveThumbnailPlacement] = []
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private var watchdog = WallpaperFrameWatchdog(limit: WallpaperFrameWatchdog.thumbnailLimit)
    /// Bumped on every pause, so ticks drawn before it never reach the watchdog.
    @ObservationIgnored private var watchdogRun = 0
    /// What the tiles are laid out for. Another screen's tiles can lower the shared one.
    @ObservationIgnored private var quality: LiveThumbnailQuality
    
    private var hasDrawableTile: Bool {
        guard let first = tiles.first, motion(isCovered: first.isUnderAnotherScreen) == .animating else { return false }
        return !LiveThumbnailPlacement.animatedIndices(of: tiles.map(\.placement), isRightToLeft: first.isInRightToLeftWindow).isEmpty
    }
    
    init(isEnabled: Bool = ChatLiveWallpaperView.isEnabled, conditions: LiveWallpaperConditions = .shared) {
        self.isEnabled = isEnabled
        self.conditions = conditions
        quality = conditions.thumbnailQuality
        
        // Locking the screen, the app switcher and Control Center all deactivate the scene.
        NotificationCenter.default.publisher(for: UIScene.didActivateNotification)
            .sink { [weak self] notification in
                self?.sceneDidChange(notification.object, isActive: true)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)
            .sink { [weak self] notification in
                self?.sceneDidChange(notification.object, isActive: false)
            }
            .store(in: &cancellables)
    }
    
    /// Ignores what only pauses the tiles. One that isn't on screen gets its view too, which holds nothing until its turn.
    func canAnimate(_ artwork: ChatArtwork) -> Bool {
        isEnabled && artwork.isLive && policy.motion != .still && !conditions.unavailableArtworks.contains(artwork)
    }
    
    func add(_ tile: LiveThumbnailUIView) {
        tiles.append(tile)
        guard link == nil else {
            resumeLink()
            return
        }
        isSceneActive = tile.isSceneActive
        let link = CADisplayLink(target: self, selector: #selector(linkDidFire))
        let framesPerSecond = Float(Self.framesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: framesPerSecond, maximum: framesPerSecond, preferred: framesPerSecond)
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    
    func remove(_ tile: LiveThumbnailUIView) {
        tiles.removeAll { $0 === tile }
        guard tiles.isEmpty else { return }
        // The link keeps this object alive.
        link?.invalidate()
        link = nil
        stopDrawableTileCheck()
    }
    
    func tick(at now: TimeInterval) {
        if let lastTick, now - lastTick > Self.longestTick {
            pause(tiles, at: lastTick)
        }
        lastTick = now
        if quality != conditions.thumbnailQuality {
            updateQuality()
        }
        
        guard let first = tiles.first, motion(isCovered: first.isUnderAnotherScreen) == .animating else {
            pause(tiles, at: now)
            pauseLink()
            return
        }
        
        for tile in tiles where tile.isInOtherAppearance {
            tile.stop()
        }
        
        let placements = tiles.map(\.placement)
        // The run loop tracks while a finger scrolls anything, also a row without live tiles.
        let isScrolling = placements != lastPlacements || RunLoop.main.currentMode == .tracking
        lastPlacements = placements
        
        let indices = LiveThumbnailPlacement.animatedIndices(of: placements, isRightToLeft: first.isInRightToLeftWindow)
        for (index, tile) in tiles.enumerated() where !indices.contains(index) {
            if placements[index].visibleFrame.isEmpty {
                tile.stop()
            } else {
                tile.pause(at: now)
            }
        }
        guard !indices.isEmpty else {
            // Every tile's clock is held already, so the tick that resumes the link skips the gap pause and keeps the watchdog's frames.
            lastTick = nil
            pauseLink()
            return
        }
        
        let animated = indices.map { tiles[$0] }
        if !isScrolling, !tiles.contains(where: \.isStarting) {
            animated.first(where: \.isStopped)?.start()
        }
        draw(animated.filter(\.isReady), at: now)
    }
    
    func recordTick(gpuTime: TimeInterval, endingAt end: TimeInterval) {
        // Frames drawn before a drop, also one that another screen's tiles caused, say nothing about the lower resolution.
        guard quality == conditions.thumbnailQuality else { return }
        if watchdog.recordFrame(duration: gpuTime, endingAt: end) {
            conditions.reportSlowThumbnails()
        }
    }
    
    private func updateQuality() {
        quality = conditions.thumbnailQuality
        tiles.forEach { $0.updateLayout() }
        watchdog = WallpaperFrameWatchdog(limit: WallpaperFrameWatchdog.thumbnailLimit)
        watchdogRun += 1
    }
    
    @objc private func linkDidFire() {
        tick(at: CACurrentMediaTime())
    }
    
    private func motion(isCovered: Bool) -> WallpaperMotionPolicy.Motion {
        policy.including(isInWindow: true, isSceneActive: isSceneActive, isCovered: isCovered).motion
    }
    
    private func sceneDidChange(_ scene: Any?, isActive: Bool) {
        guard let scene = scene as? UIScene, scene === tiles.first?.window?.windowScene, isActive != isSceneActive else { return }
        isSceneActive = isActive
        resumeLink()
    }
    
    /// The next tick pauses it again if no tile can draw.
    private func resumeLink() {
        stopDrawableTileCheck()
        link?.isPaused = false
    }
    
    private func pauseLink() {
        guard let link else { return }
        link.isPaused = true
        // The policy and the scene resume the link themselves.
        if motion(isCovered: false) == .animating {
            startDrawableTileCheck()
        }
    }
    
    private func startDrawableTileCheck() {
        guard drawableTileCheck == nil else { return }
        let timer = Timer(timeInterval: ChatLiveWallpaperUIView.coverCheckInterval, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                if self.hasDrawableTile {
                    self.resumeLink()
                }
            }
        }
        // Also while a finger scrolls.
        RunLoop.main.add(timer, forMode: .common)
        drawableTileCheck = timer
    }
    
    private func stopDrawableTileCheck() {
        drawableTileCheck?.invalidate()
        drawableTileCheck = nil
    }
    
    private func pause(_ tiles: [LiveThumbnailUIView], at time: TimeInterval) {
        tiles.forEach { $0.pause(at: time) }
        watchdog.restart()
        watchdogRun += 1
    }
    
    /// Skips the tick while the last one is still being drawn, so the main thread never waits for a drawable.
    private func draw(_ tiles: [LiveThumbnailUIView], at now: TimeInterval) {
        guard !isDrawing, let commandQueue = LiveWallpaperShader.commandQueue else { return }
        var commandBuffer: MTLCommandBuffer?
        let frames = tiles.compactMap { tile in
            tile.drawFrame(at: now) {
                commandBuffer = commandBuffer ?? commandQueue.makeCommandBuffer()
                return commandBuffer
            }
        }
        guard let commandBuffer, !frames.isEmpty else { return }
        
        isDrawing = true
        let run = watchdogRun
        commandBuffer.addCompletedHandler { [weak self] buffer in
            let isComplete = buffer.status == .completed
            let gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
            let end = buffer.gpuEndTime
            Task { @MainActor in
                if isComplete {
                    frames.forEach { $0.surface.alpha = $0.opacity }
                }
                self?.tickDidComplete(watchdogRun: run, gpuTime: gpuTime, end: end)
            }
        }
        commandBuffer.commit()
    }
    
    private func tickDidComplete(watchdogRun run: Int, gpuTime: TimeInterval, end: TimeInterval) {
        isDrawing = false
        if run == watchdogRun, gpuTime > 0 {
            recordTick(gpuTime: gpuTime, endingAt: end)
        }
    }
}
