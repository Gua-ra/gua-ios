//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import MetalKit
import SwiftUI

extension EnvironmentValues {
    @Entry var chatWallpaperComposer: ChatWallpaperComposer?
    /// True while a full-screen call covers the chat. The call is an overlay, not a presentation, and is not detected by `isUnderAnotherScreen`.
    @Entry var isChatHiddenByOverlay = false
}

extension View {
    func reportsChatWallpaperComposerTop(to composer: ChatWallpaperComposer) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composer.top = $0 }
    }
}

final class ChatWallpaperComposer {
    private static var rooms: [String: ChatWallpaperComposer] = [:]
    
    /// Top edge of the composer, or of the controls in the theme preview, in the global coordinate space.
    var top: CGFloat?
    
    static func forRoom(_ roomID: String) -> ChatWallpaperComposer {
        if let composer = rooms[roomID] {
            return composer
        }
        let composer = ChatWallpaperComposer()
        rooms[roomID] = composer
        return composer
    }
}

struct ChatLiveWallpaperView: View {
    let artwork: ChatArtwork
    let composer: ChatWallpaperComposer
    var conditions = LiveWallpaperConditions.shared
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.isChatHiddenByOverlay) private var isHiddenByOverlay
    
    @State private var isOnScreen = false
    @State private var globalTop: CGFloat?
    @State private var parallax = WallpaperParallax()
    
    static var isEnabled: Bool {
        !ProcessInfo.isRunningTests && !ProcessInfo.isXcodePreview
    }
    
    var body: some View {
        let policy = conditions.policy(for: artwork, isOnScreen: isOnScreen, isCovered: isHiddenByOverlay, reducesMotion: reducesMotion)
        // Independent of the policy because the still must keep its oversized frame when tilting stops.
        let stillParallax = WallpaperTiltSensor.shared.isSupported ? parallax : nil
        let rendersLive = artwork.isLive && policy.motion != .still
        let tilts = stillParallax != nil && policy.tiltMotion != .still
        let showsOverlay = rendersLive || tilts
        
        ChatArtworkView(artwork: artwork, parallax: stillParallax)
            .overlay {
                ZStack {
                    if showsOverlay {
                        ChatLiveWallpaperRepresentable(artwork: artwork,
                                                       policy: policy,
                                                       isDark: colorScheme == .dark,
                                                       composer: composer,
                                                       conditions: conditions,
                                                       parallax: stillParallax,
                                                       globalTop: globalTop)
                            .id(artwork)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    }
                }
                .animation(Self.overlayAnimation(isShown: showsOverlay, reducesMotion: reducesMotion), value: showsOverlay)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { globalTop = $0 }
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .onChange(of: policy.tiltMotion == .still) { _, isStill in
                if isStill {
                    settleTilt()
                }
            }
    }
    
    static func isShown(for artwork: ChatArtwork,
                        composer: ChatWallpaperComposer?,
                        isEnabled: Bool = isEnabled,
                        isTiltSupported: Bool = WallpaperTiltSensor.shared.isSupported) -> Bool {
        isEnabled && composer != nil && (artwork.isLive || isTiltSupported)
    }
    
    /// Insertion is not animated because the new view must be laid out immediately.
    static func overlayAnimation(isShown: Bool, reducesMotion: Bool) -> Animation? {
        isShown || reducesMotion ? nil : .easeInOut(duration: LiveWallpaperClock.restartFade)
    }
    
    private func settleTilt() {
        let parallax = parallax
        withAnimation(nil) {
            if reducesMotion {
                parallax.tilt = .zero
            } else {
                parallax.moveStillToAppliedTilt()
            }
        }
        parallax.forgetAppliedTilt()
        guard !reducesMotion else { return }
        // Start the animation in a later update. In the current one, it would start from the still's previous position.
        Task {
            withAnimation(.easeOut(duration: 0.3).delay(artwork.isLive ? LiveWallpaperClock.restartFade : 0)) {
                parallax.tilt = .zero
            }
        }
    }
}

/// Covers the still's entire aspect-fill rect because the first live frame must match the still.
/// Uses the full view size, not the visible chat area, which keeps the image in place when the keyboard opens.
struct LiveWallpaperLayout: Equatable {
    /// Maximum drawable area as a multiple of the visible area. Limits memory use in wide views.
    static let maximumAreaRatio: CGFloat = 2
    /// Visible chat height, in points, below which the wallpaper is treated as covered. Includes a rounding tolerance.
    static let minimumVisibleChatHeight: CGFloat = 4
    
    let viewSize: CGSize
    let rect: CGRect
    let drawableSize: CGSize
    /// Visible area in drawable pixels, plus a one-pixel margin because upscaling samples neighbouring pixels.
    let scissor: CGRect?
    
    var shownShare: CGRect? {
        let shown = CGRect(origin: .zero, size: viewSize).intersection(rect)
        guard !shown.isEmpty, rect.width > 0, rect.height > 0 else { return nil }
        return CGRect(x: (shown.minX - rect.minX) / rect.width,
                      y: (shown.minY - rect.minY) / rect.height,
                      width: shown.width / rect.width,
                      height: shown.height / rect.height)
    }
    
    init(artwork: ChatArtwork, viewSize: CGSize, displayScale: CGFloat, resolution: CGFloat = 0.5, tilts: Bool = false) {
        self.viewSize = viewSize
        rect = if tilts {
            WallpaperStillLayout(viewSize: viewSize).imageRect(anchor: artwork.anchor, at: .zero)
        } else {
            ChatBackgroundPhotoLayout.rect(of: ChatArtwork.pixelSize, filling: viewSize, alignX: artwork.anchor.x, alignY: artwork.anchor.y)
        }
        
        let visibleArea = viewSize.width * viewSize.height
        let rectArea = rect.width * rect.height
        let cap = rectArea > 0 ? min(1, (Self.maximumAreaRatio * visibleArea / rectArea).squareRoot()) : 1
        let scale = max(displayScale, 1) * resolution * cap
        drawableSize = CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        
        guard rect.width > 0, rect.height > 0, drawableSize.width >= 1, drawableSize.height >= 1 else {
            scissor = nil
            return
        }
        
        let scaleX = drawableSize.width / rect.width
        let scaleY = drawableSize.height / rect.height
        
        let shown = CGRect(origin: .zero, size: viewSize).intersection(rect)
        if shown.isEmpty {
            scissor = nil
        } else {
            let minX = max(((shown.minX - rect.minX) * scaleX).rounded(.down) - 1, 0)
            let minY = max(((shown.minY - rect.minY) * scaleY).rounded(.down) - 1, 0)
            let maxX = min(((shown.maxX - rect.minX) * scaleX).rounded(.up) + 1, drawableSize.width)
            let maxY = min(((shown.maxY - rect.minY) * scaleY).rounded(.up) + 1, drawableSize.height)
            scissor = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
    }
    
    /// Edges in canvas coordinates, not clamped to the canvas.
    static func visibleChat(canvasHeight: CGFloat,
                            canvasGlobalTop: CGFloat?,
                            composerGlobalTop: CGFloat?,
                            topInset: CGFloat,
                            bottomInset: CGFloat,
                            windowBottomInset: CGFloat?) -> (top: CGFloat, bottom: CGFloat) {
        if let canvasGlobalTop, let composerGlobalTop {
            return (topInset, composerGlobalTop - canvasGlobalTop)
        }
        // The window's bottom inset excludes the keyboard, which the view's own inset can include.
        return (topInset, canvasHeight - min(bottomInset, windowBottomInset ?? 0))
    }
    
    static func showsChat(visibleTop: CGFloat, visibleBottom: CGFloat) -> Bool {
        visibleBottom - visibleTop >= minimumVisibleChatHeight
    }
}

struct LiveWallpaperFrame: Equatable {
    let layout: LiveWallpaperLayout
    let scissor: CGRect?
    let isDark: Bool
    let time: Float
    var isShownWithTransaction = false
    
    /// All layouts have the artwork's aspect ratio and can be compared in normalized coordinates. The 0.5 px outset covers
    /// texture filtering at the visible edge.
    func showsOnlyDrawnPixels(in newLayout: LiveWallpaperLayout) -> Bool {
        guard let scissor, let shown = newLayout.shownShare else { return true }
        let drawable = CGRect(origin: .zero, size: layout.drawableSize)
        let needed = CGRect(x: shown.minX * drawable.width,
                            y: shown.minY * drawable.height,
                            width: shown.width * drawable.width,
                            height: shown.height * drawable.height)
            .insetBy(dx: -0.5, dy: -0.5)
            .intersection(drawable)
        return needed.isEmpty || scissor.contains(needed)
    }
}

extension LiveWallpaperUniforms {
    static func frame(in layout: LiveWallpaperLayout,
                      origin: SIMD2<Float>,
                      tilt: SIMD2<Double> = .zero,
                      isDark: Bool,
                      time: Float,
                      pulse: Float,
                      animates: Bool) -> LiveWallpaperUniforms {
        LiveWallpaperUniforms(res: SIMD2(Float(layout.drawableSize.width), Float(layout.drawableSize.height)),
                              tilt: SIMD2(Float(tilt.x), Float(tilt.y)),
                              origin: origin,
                              time: time,
                              dark: isDark ? 1 : 0,
                              pulse: animates ? pulse : 0)
    }
}

private struct ChatLiveWallpaperRepresentable: UIViewRepresentable {
    let artwork: ChatArtwork
    let policy: WallpaperMotionPolicy
    let isDark: Bool
    let composer: ChatWallpaperComposer
    let conditions: LiveWallpaperConditions
    let parallax: WallpaperParallax?
    let globalTop: CGFloat?
    
    func makeUIView(context: Context) -> ChatLiveWallpaperUIView {
        ChatLiveWallpaperUIView(artwork: artwork, parallax: parallax, plate: LiveWallpaperPlate(artwork: artwork), conditions: conditions)
    }
    
    func updateUIView(_ view: ChatLiveWallpaperUIView, context: Context) {
        view.composer = composer
        view.globalTop = globalTop
        view.isDark = isDark
        view.policy = policy
    }
}

final class ChatLiveWallpaperUIView: UIView, MTKViewDelegate {
    /// Polling interval in seconds. Presentations, hidden windows and composer movement do not post notifications.
    static let coverCheckInterval: TimeInterval = 0.25
    
    var composer: ChatWallpaperComposer?
    var globalTop: CGFloat?
    /// Time in seconds after a size change during which frames are rendered without a scissor rect.
    var resizeDuration: TimeInterval = 0.5
    /// Time in seconds after a system appearance change during which frames are only presented with a Core Animation transaction.
    /// A frame presented directly could appear before the appearance change.
    var appearanceHold: TimeInterval = 0.5
    
    var isDark = false {
        didSet {
            guard isDark != oldValue else { return }
            updateAppearance()
            applyMotion()
        }
    }
    
    var policy = WallpaperMotionPolicy(isOnScreen: false) {
        didSet {
            if policy != oldValue {
                applyMotion()
            }
        }
    }
    
    private let artwork: ChatArtwork
    private let parallax: WallpaperParallax?
    private let plate: LiveWallpaperPlate?
    private let pipelines: LiveWallpaperPipelines
    private let conditions: LiveWallpaperConditions
    private lazy var metalView = MTKView()
    private var pipeline: MTLRenderPipelineState?
    private var layout: LiveWallpaperLayout?
    private var drawsDark = false
    var clock: LiveWallpaperClock
    var watchdog = WallpaperFrameWatchdog()
    private var watchdogRun = 0
    /// Tracked through `UIScene` notifications because `scenePhase` is only updated in SwiftUI scenes.
    private var isSceneActive = false
    private var isSceneInForeground = false
    /// Observed directly because SwiftUI does not update `policy` during the removal transition and may reuse the view afterwards.
    private var isStoppedByDevice = false
    private var isCovered = false
    private var coverCheck: Timer?
    private var cancellables = Set<AnyCancellable>()
    private(set) var hasDrawnFrame = false
    private(set) var drawnFrame: LiveWallpaperFrame?
    private var resizeEnd: TimeInterval = 0
    private var frameOpacity: CGFloat = 1
    private var frameGeneration = 0
    private var needsPausedFrame = true
    private var appearanceHoldEnd: TimeInterval = 0
    /// Last known window appearance. Distinguishes system appearance changes from changes in the theme preview.
    private var windowStyle = UIUserInterfaceStyle.unspecified
    private var framePresentedOnItsOwn: (number: Int, buffer: MTLCommandBuffer)?
    private var framesPresentedOnTheirOwn = 0
    private var tiltTracker = WallpaperTiltTracker()
    private(set) var isTilting = false
    
    private var hasPlateToDraw: Bool {
        plate == nil || plate?.texture != nil
    }
    
    private var motion: WallpaperMotionPolicy.Motion {
        guard pipeline != nil, hasPlateToDraw, !watchdog.hasTripped, !isStoppedByDevice else { return .still }
        return policy.including(isInWindow: window != nil, isSceneActive: isSceneActive, isCovered: isCovered).motion
    }
    
    private var tiltMotion: WallpaperMotionPolicy.Motion {
        guard parallax != nil, !isStoppedByDevice else { return .still }
        return policy.including(isInWindow: window != nil, isSceneActive: isSceneActive, isCovered: isCovered).tiltMotion
    }
    
    private var deviceStopsMotion: Bool {
        conditions.policy(for: artwork, isOnScreen: true, reducesMotion: false).tiltMotion == .still
    }
    
    private var visibleChat: (top: CGFloat, bottom: CGFloat) {
        LiveWallpaperLayout.visibleChat(canvasHeight: bounds.height,
                                        canvasGlobalTop: globalTop,
                                        composerGlobalTop: composer?.top,
                                        topInset: safeAreaInsets.top,
                                        bottomInset: safeAreaInsets.bottom,
                                        windowBottomInset: window?.safeAreaInsets.bottom)
    }
    
    /// iOS does not allow GPU work in the background. Inactive foreground scenes can still render.
    private var canUseGPU: Bool {
        window != nil && isSceneInForeground
    }
    
    private var isCoveredInUIKit: Bool {
        let chat = visibleChat
        return isUnderAnotherScreen || !LiveWallpaperLayout.showsChat(visibleTop: chat.top, visibleBottom: chat.bottom)
    }
    
    init(artwork: ChatArtwork,
         parallax: WallpaperParallax?,
         plate: LiveWallpaperPlate?,
         pipelines: LiveWallpaperPipelines = .shared,
         conditions: LiveWallpaperConditions = .shared) {
        self.artwork = artwork
        self.parallax = parallax
        self.plate = plate
        self.pipelines = pipelines
        self.conditions = conditions
        clock = LiveWallpaperClock(stillTime: artwork.stillTime ?? 0)
        super.init(frame: .zero)
        
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: Self, _) in
            view.setNeedsLayout()
        }
        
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
        NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)
            .sink { [weak self] notification in
                self?.sceneDidChange(notification.object, isInForeground: false)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIScene.willEnterForegroundNotification)
            .sink { [weak self] notification in
                self?.sceneDidChange(notification.object, isInForeground: true)
            }
            .store(in: &cancellables)
        observeDeviceConditions()
        
        if artwork.isLive {
            setUpRenderer()
        }
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        guard artwork.isLive else { return }
        
        let layout = LiveWallpaperLayout(artwork: artwork, viewSize: bounds.size, displayScale: traitCollection.displayScale, tilts: parallax != nil)
        guard layout != self.layout else { return }
        resizeEnd = CACurrentMediaTime() + max(resizeDuration, UIView.inheritedAnimationDuration)
        self.layout = layout
        metalView.frame = layout.rect
        metalView.drawableSize = layout.drawableSize
        loadPlate()
        if drawnFrame?.showsOnlyDrawnPixels(in: layout) == false {
            // The last frame does not cover the new visible area. Present a complete frame in the same transaction as the size change.
            drawWithTransaction()
            if drawnFrame?.layout != layout {
                UIView.performWithoutAnimation {
                    hideFrame()
                }
            }
        }
        if drawnFrame?.layout != layout {
            requestPausedFrame()
        }
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        let state = window?.windowScene?.activationState
        isSceneActive = state == .foregroundActive
        isSceneInForeground = state == .foregroundActive || state == .foregroundInactive
        noteWindowStyle()
        updateAppearance()
        setNeedsLayout()
        applyMotion()
    }
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { }
    
    func draw(in view: MTKView) {
        let currentMotion = motion
        guard currentMotion != .still, canUseGPU, let pipeline, let layout, let commandQueue = LiveWallpaperShader.commandQueue else {
            return
        }
        
        let now = CACurrentMediaTime()
        guard view.presentsWithTransaction || now >= appearanceHoldEnd else { return }
        let animates = currentMotion == .animating
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }
        if animates {
            // Advance only when a frame is rendered. The first frame must match the still's time.
            clock.advance(to: now)
        }
        
        pass.colorAttachments[0].loadAction = .dontCare
        // UIKit stretches the last frame during an animated size change, which exposes pixels outside the scissor rect.
        let scissor = now < resizeEnd ? nil : layout.scissor
        let uniforms = LiveWallpaperUniforms.frame(in: layout,
                                                   origin: .zero,
                                                   tilt: parallax?.appliedTilt ?? .zero,
                                                   isDark: drawsDark,
                                                   time: clock.time(at: now),
                                                   pulse: 0,
                                                   animates: animates)
        LiveWallpaperShader.encode(pipeline,
                                   uniforms: uniforms,
                                   plate: plate?.texture,
                                   pass: pass,
                                   scissor: scissor.map { MTLScissorRect($0) },
                                   into: commandBuffer)
        drawnFrame = LiveWallpaperFrame(layout: layout,
                                        scissor: scissor,
                                        isDark: drawsDark,
                                        time: uniforms.time,
                                        isShownWithTransaction: view.presentsWithTransaction)
        
        let generation = frameGeneration
        let run = animates ? watchdogRun : nil
        let ownFrame = view.presentsWithTransaction ? nil : framesPresentedOnTheirOwn + 1
        commandBuffer.addCompletedHandler { [weak self] buffer in
            let isComplete = buffer.status == .completed
            let gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
            let end = buffer.gpuEndTime
            Task { @MainActor in
                self?.frameDidComplete(isComplete: isComplete, generation: generation, watchdogRun: run, gpuTime: gpuTime, end: end)
                self?.ownFrameDidComplete(ownFrame)
            }
        }
        if let ownFrame {
            commandBuffer.present(drawable)
            commandBuffer.commit()
            framesPresentedOnTheirOwn = ownFrame
            framePresentedOnItsOwn = (ownFrame, commandBuffer)
        } else {
            commandBuffer.commit()
            commandBuffer.waitUntilScheduled()
            drawable.present()
        }
        needsPausedFrame = false
        fadeAtRestart(at: now)
    }
    
    private func fadeAtRestart(at time: TimeInterval) {
        frameOpacity = clock.restartOpacity(at: time)
        guard hasDrawnFrame else { return }
        if frameOpacity < 1 {
            // The still does not follow the tilt while it is covered. Align it before the frame fades out.
            moveStillToFrame()
        }
        if metalView.alpha != frameOpacity {
            metalView.alpha = frameOpacity
        }
    }
    
    private func setUpRenderer() {
        metalView.device = LiveWallpaperShader.device
        metalView.colorPixelFormat = LiveWallpaperShader.pixelFormat
        metalView.framebufferOnly = true
        metalView.autoResizeDrawable = false
        metalView.preferredFramesPerSecond = WallpaperFrameWatchdog.framesPerSecond
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = true
        metalView.isUserInteractionEnabled = false
        metalView.alpha = 0
        (metalView.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalView.delegate = self
        addSubview(metalView)
        
        plate?.onLoad = { [weak self] in
            self?.needsPausedFrame = true
            self?.applyMotion()
        }
        
        Task { [weak self, artwork, pipelines] in
            let pipeline = await pipelines.pipeline(for: artwork)
            guard let self, let pipeline else { return }
            self.pipeline = pipeline
            applyMotion()
        }
    }
    
    /// The system takes snapshots of backgrounded apps in both appearances. Hide the frame for the other appearance instead of discarding it.
    private func updateAppearance() {
        guard artwork.isLive else { return }
        if drawsDark != isDark, layout == nil || (plate == nil ? canUseGPU : isSceneActive) {
            drawsDark = isDark
            if let window, window.traitCollection.userInterfaceStyle != windowStyle {
                windowStyle = window.traitCollection.userInterfaceStyle
                holdOwnFrames()
            }
            if plate == nil {
                drawWithTransaction()
                if drawnFrame?.isDark != drawsDark {
                    UIView.performWithoutAnimation {
                        hideFrame()
                    }
                    requestPausedFrame()
                }
            } else {
                UIView.performWithoutAnimation {
                    hideFrame()
                }
                clock = LiveWallpaperClock(stillTime: artwork.stillTime ?? 0)
                loadPlate()
            }
        }
        metalView.isHidden = drawsDark != isDark
        if metalView.isHidden {
            moveStillToFrame()
        }
    }
    
    private func loadPlate() {
        guard let plate, let layout else { return }
        plate.load(isDark: drawsDark, size: layout.drawableSize)
    }
    
    private func applyMotion() {
        updateCoverCheck()
        updateTilt()
        guard pipeline != nil else { return }
        
        switch motion {
        case .animating:
            metalView.enableSetNeedsDisplay = false
            metalView.isPaused = false
        case .paused, .still:
            clock.pause(at: CACurrentMediaTime())
            watchdog.restart()
            watchdogRun += 1
            metalView.isPaused = true
            metalView.enableSetNeedsDisplay = true
            if motion == .paused {
                drawPausedFrameIfNeeded()
            } else if !hasPlateToDraw || !policy.isRendererAvailable {
                // Hide the frame when its plate or renderer is unavailable, which can happen after the first frame.
                // After any other stop, SwiftUI removes the view, with a crossfade unless Reduce Motion is enabled.
                hideFrame()
            }
        }
    }
    
    private func updateTilt() {
        let isTilting = tiltMotion == .animating
        guard isTilting != self.isTilting else { return }
        self.isTilting = isTilting
        
        if isTilting {
            WallpaperTiltSensor.shared.subscribe(self) { [weak self] rate, time in
                self?.sampleTilt(rate: rate, at: time)
            }
        } else {
            WallpaperTiltSensor.shared.unsubscribe(self)
            tiltTracker.stop()
        }
    }
    
    private func sampleTilt(rate: SIMD3<Double>, at time: TimeInterval) {
        let deviceTilt = tiltTracker.sample(rate: rate, at: time)
        let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        // Do not move the still while a live frame covers it, to avoid unnecessary redraws.
        parallax?.apply(WallpaperScreenRotation(orientation).interfaceTilt(deviceTilt), movesStill: !hasDrawnFrame)
    }
    
    private func sceneDidChange(_ scene: Any?, isActive: Bool) {
        guard let scene = scene as? UIScene, scene === window?.windowScene, isActive != isSceneActive else { return }
        isSceneActive = isActive
        noteWindowStyle()
        updateAppearance()
        applyMotion()
    }
    
    private func sceneDidChange(_ scene: Any?, isInForeground: Bool) {
        guard let scene = scene as? UIScene, scene === window?.windowScene, isInForeground != isSceneInForeground else { return }
        isSceneInForeground = isInForeground
        noteWindowStyle()
        updateAppearance()
        drawPausedFrameIfNeeded()
    }
    
    private func requestPausedFrame() {
        needsPausedFrame = true
        drawPausedFrameIfNeeded()
    }
    
    private func drawPausedFrameIfNeeded() {
        guard needsPausedFrame, pipeline != nil, metalView.isPaused, canUseGPU else { return }
        metalView.setNeedsDisplay()
    }
    
    private func drawWithTransaction() {
        // Wait for the in-flight frame. It would otherwise also be presented with a transaction, possibly after this one.
        framePresentedOnItsOwn?.buffer.waitUntilCompleted()
        metalView.presentsWithTransaction = true
        metalView.draw()
        metalView.presentsWithTransaction = false
    }
    
    private func noteWindowStyle() {
        if let window {
            windowStyle = window.traitCollection.userInterfaceStyle
        }
    }
    
    private func ownFrameDidComplete(_ number: Int?) {
        if let number, framePresentedOnItsOwn?.number == number {
            framePresentedOnItsOwn = nil
        }
    }
    
    private func holdOwnFrames() {
        appearanceHoldEnd = CACurrentMediaTime() + appearanceHold
        Task { [weak self, appearanceHold] in
            try? await Task.sleep(for: .seconds(appearanceHold))
            self?.drawPausedFrameIfNeeded()
        }
    }
    
    private func hideFrame() {
        frameGeneration += 1
        hasDrawnFrame = false
        if metalView.alpha != 0 {
            metalView.alpha = 0
        }
        moveStillToFrame()
    }
    
    private func moveStillToFrame() {
        // A view without a window may be in its removal transition. Moving the still would interrupt its return to the neutral position.
        if window != nil {
            parallax?.moveStillToAppliedTilt()
        }
    }
    
    private func frameDidComplete(isComplete: Bool, generation: Int, watchdogRun run: Int?, gpuTime: TimeInterval, end: TimeInterval) {
        if isComplete, generation == frameGeneration, !hasDrawnFrame {
            hasDrawnFrame = true
            metalView.alpha = frameOpacity
        }
        
        guard let run, run == watchdogRun, gpuTime > 0 else { return }
        if watchdog.recordFrame(duration: gpuTime, endingAt: end) {
            applyMotion()
            conditions.reportSlowFrames()
        }
    }
    
    private func observeDeviceConditions() {
        withObservationTracking {
            _ = deviceStopsMotion
        } onChange: { [weak self] in
            // Observation calls `onChange` before the value changes.
            Task { @MainActor in
                self?.deviceConditionsDidChange()
            }
        }
    }
    
    private func deviceConditionsDidChange() {
        observeDeviceConditions()
        guard deviceStopsMotion != isStoppedByDevice else { return }
        isStoppedByDevice.toggle()
        applyMotion()
    }
    
    private func updateCoverCheck() {
        let isNeeded = (pipeline != nil || parallax != nil) && window != nil && policy.isOnScreen && isSceneActive
        
        if !isNeeded {
            coverCheck?.invalidate()
            coverCheck = nil
            isCovered = false
        } else if coverCheck == nil {
            isCovered = isCoveredInUIKit
            coverCheck = Timer.scheduledTimer(withTimeInterval: Self.coverCheckInterval, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                MainActor.assumeIsolated {
                    self.checkCover()
                }
            }
        }
    }
    
    private func checkCover() {
        let isCovered = isCoveredInUIKit
        guard isCovered != self.isCovered else { return }
        self.isCovered = isCovered
        applyMotion()
    }
}

extension UIView {
    /// The app lock hides the window. Sheets, covers, menus and alerts are presented by a controller in the parent chain.
    var isUnderAnotherScreen: Bool {
        if window?.isHidden == true {
            return true
        }
        var controller = sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
        while let current = controller {
            if current.presentedViewController != nil {
                return true
            }
            controller = current.parent
        }
        return false
    }
}

extension MTLScissorRect {
    init(_ rect: CGRect) {
        self.init(x: Int(rect.minX), y: Int(rect.minY), width: Int(rect.width), height: Int(rect.height))
    }
}
