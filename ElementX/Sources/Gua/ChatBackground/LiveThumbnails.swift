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
    @Entry var liveThumbnails: LiveThumbnails?
}

extension View {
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

/// All rects are in window coordinates.
nonisolated struct LiveThumbnailPlacement: Equatable {
    static let minimumVisibleShare = 0.5
    static let maximumAnimatedTiles = 16
    
    let frame: CGRect
    let visibleFrame: CGRect
    let viewport: CGRect
    
    private var isHalfVisible: Bool {
        let area = frame.width * frame.height
        return area > 0 && visibleFrame.width * visibleFrame.height >= area * Self.minimumVisibleShare
    }
    
    static func animatedIndices(of placements: [LiveThumbnailPlacement], isRightToLeft: Bool) -> [Int] {
        let ranks = placements.map { $0.rank(isRightToLeft: isRightToLeft) }
        let candidates = placements.indices.filter { placements[$0].isHalfVisible }
        return Array(candidates.sorted { ranks[$0].lexicographicallyPrecedes(ranks[$1]) }.prefix(maximumAnimatedTiles))
    }
    
    /// Rounded to whole points because floating-point errors would otherwise determine the order of equidistant tiles.
    private func rank(isRightToLeft: Bool) -> [CGFloat] {
        let distance = hypot(frame.midX - viewport.midX, frame.midY - viewport.midY)
        return [distance.rounded(), frame.minY.rounded(), isRightToLeft ? -frame.midX : frame.midX]
    }
}

@Observable
final class LiveThumbnails {
    static let framesPerSecond = 15
    /// In seconds. A longer gap indicates that the display link was suspended and is excluded from the clocks.
    private static let longestTick: TimeInterval = 0.5
    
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
    @ObservationIgnored private(set) var link: CADisplayLink?
    /// Polls for presentations, hidden windows and scrolling, which do not post notifications.
    @ObservationIgnored private var drawableTileCheck: Timer?
    @ObservationIgnored private var isSceneActive = false
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var lastTick: TimeInterval?
    @ObservationIgnored private var lastPlacements: [LiveThumbnailPlacement] = []
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private var watchdog = WallpaperFrameWatchdog(limit: WallpaperFrameWatchdog.thumbnailLimit)
    @ObservationIgnored private var watchdogRun = 0
    @ObservationIgnored private var quality: LiveThumbnailQuality
    
    private var hasDrawableTile: Bool {
        guard let first = tiles.first, motion(isCovered: first.isUnderAnotherScreen) == .animating else { return false }
        return !LiveThumbnailPlacement.animatedIndices(of: tiles.map(\.placement), isRightToLeft: first.isInRightToLeftWindow).isEmpty
    }
    
    init(isEnabled: Bool = ChatLiveWallpaperView.isEnabled, conditions: LiveWallpaperConditions = .shared) {
        self.isEnabled = isEnabled
        self.conditions = conditions
        quality = conditions.thumbnailQuality
        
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
        // The display link retains this object until it is invalidated.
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
        // The run loop is in tracking mode during any scroll, including scroll views without live tiles.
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
            // All clocks are already paused. Reset `lastTick` to skip the gap handling on the next tick, which would restart the watchdog.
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
    
    private func resumeLink() {
        stopDrawableTileCheck()
        link?.isPaused = false
    }
    
    private func pauseLink() {
        guard let link else { return }
        link.isPaused = true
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
    
    /// Skips the tick while a frame is in flight because `nextDrawable()` blocks the main thread when no drawable is available.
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
