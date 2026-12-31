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
    /// Nil outside the chat and the theme preview, which disables the live wallpaper.
    @Entry var chatWallpaperSendPulse: ChatWallpaperSendPulse?
    /// True while a full-screen call covers the chat. The call is an overlay, not a presentation, and is not detected by `isUnderAnotherScreen`.
    @Entry var isChatHiddenByOverlay = false
}

extension View {
    func reportsChatWallpaperComposerTop(to sendPulse: ChatWallpaperSendPulse) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { sendPulse.composerTop = $0 }
    }
}

struct ChatLiveWallpaperView: View {
    let artwork: ChatArtwork
    let sendPulse: ChatWallpaperSendPulse
    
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
        let policy = LiveWallpaperConditions.shared.policy(for: artwork, isOnScreen: isOnScreen, isCovered: isHiddenByOverlay, reducesMotion: reducesMotion)
        // Independent of the policy because the still must keep its oversized frame when tilting stops.
        let stillParallax = WallpaperTiltSensor.shared.isSupported ? parallax : nil
        let rendersLive = artwork.isLive && policy.motion != .still
        let tilts = stillParallax != nil && policy.tiltMotion != .still
        
        ChatArtworkView(artwork: artwork, parallax: stillParallax)
            .overlay {
                if rendersLive || tilts {
                    ChatLiveWallpaperRepresentable(artwork: artwork,
                                                   policy: policy,
                                                   isDark: colorScheme == .dark,
                                                   sendPulse: sendPulse,
                                                   parallax: stillParallax,
                                                   globalTop: globalTop)
                        .id(artwork)
                }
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
                        sendPulse: ChatWallpaperSendPulse?,
                        isEnabled: Bool = isEnabled,
                        isTiltSupported: Bool = WallpaperTiltSensor.shared.isSupported) -> Bool {
        isEnabled && sendPulse != nil && (artwork.isLive || isTiltSupported)
    }
    
    /// Ignores conditions that only pause the animation.
    static func canAnimate(_ artwork: ChatArtwork, reducesMotion: Bool, isEnabled: Bool = isEnabled) -> Bool {
        isEnabled && artwork.isLive && LiveWallpaperConditions.shared.policy(for: artwork, isOnScreen: true, reducesMotion: reducesMotion).motion != .still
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
            withAnimation(.easeOut(duration: 0.3)) {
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
    /// Default origin of the send pulse in the shaders, in normalized render target coordinates from the bottom left.
    static let pulseSpot = CGPoint(x: 0.83, y: 0.113)
    /// Visible chat height, in points, below which the wallpaper is treated as covered. Includes a rounding tolerance.
    static let minimumVisibleChatHeight: CGFloat = 4
    
    let viewSize: CGSize
    let rect: CGRect
    let drawableSize: CGSize
    /// Visible area in drawable pixels, plus a one-pixel margin because upscaling samples neighbouring pixels.
    let scissor: CGRect?
    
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
    
    /// Value of `u_origin`, in drawable pixels from the bottom left.
    /// The pulse is positioned within the visible chat area, not within the entire `rect`.
    func pulseOrigin(visibleTop: CGFloat, visibleBottom: CGFloat) -> SIMD2<Float> {
        guard rect.width > 0, rect.height > 0, drawableSize.width >= 1, drawableSize.height >= 1 else { return .zero }
        
        // The chat area can be empty, for example in landscape with the keyboard open.
        let top = min(max(visibleTop, 0), viewSize.height)
        let bottom = min(max(visibleBottom, top), viewSize.height)
        let spotX = viewSize.width * Self.pulseSpot.x
        let spotY = bottom - (bottom - top) * Self.pulseSpot.y
        
        let scaleX = drawableSize.width / rect.width
        let scaleY = drawableSize.height / rect.height
        return SIMD2(Float((spotX - rect.minX) * scaleX), Float(drawableSize.height - (spotY - rect.minY) * scaleY))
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
    let sendPulse: ChatWallpaperSendPulse
    let parallax: WallpaperParallax?
    let globalTop: CGFloat?
    
    func makeUIView(context: Context) -> ChatLiveWallpaperUIView {
        ChatLiveWallpaperUIView(artwork: artwork, parallax: parallax, plate: LiveWallpaperPlate(artwork: artwork))
    }
    
    func updateUIView(_ view: ChatLiveWallpaperUIView, context: Context) {
        view.sendPulse = sendPulse
        view.globalTop = globalTop
        view.isDark = isDark
        view.policy = policy
    }
}

final class ChatLiveWallpaperUIView: UIView, MTKViewDelegate {
    /// Polling interval in seconds. Presentations, hidden windows and composer movement do not post notifications.
    static let coverCheckInterval: TimeInterval = 0.25
    
    var sendPulse: ChatWallpaperSendPulse?
    var globalTop: CGFloat?
    
    var isDark = false {
        didSet {
            guard isDark != oldValue else { return }
            if plate != nil {
                updatePlateAppearance()
                applyMotion()
            } else {
                drawsDark = isDark
                requestPausedFrame()
            }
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
    private lazy var metalView = MTKView()
    private var pipeline: MTLRenderPipelineState?
    private var layout: LiveWallpaperLayout?
    private var drawsDark = false
    var clock: LiveWallpaperClock
    private var watchdog = WallpaperFrameWatchdog()
    private var watchdogRun = 0
    /// Tracked through `UIScene` notifications because `scenePhase` is only updated in SwiftUI scenes.
    private var isSceneActive = false
    private var isCovered = false
    private var coverCheck: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var lastPulse: Float = 0
    private(set) var hasDrawnFrame = false
    private var frameOpacity: CGFloat = 1
    private var frameGeneration = 0
    private var needsPausedFrame = true
    private var tiltTracker = WallpaperTiltTracker()
    private var isTilting = false
    
    private var hasPlateToDraw: Bool {
        plate == nil || plate?.texture != nil
    }
    
    private var motion: WallpaperMotionPolicy.Motion {
        guard pipeline != nil, hasPlateToDraw, !watchdog.hasTripped else { return .still }
        return policy.including(isInWindow: window != nil, isSceneActive: isSceneActive, isCovered: isCovered).motion
    }
    
    private var tiltMotion: WallpaperMotionPolicy.Motion {
        guard parallax != nil else { return .still }
        return policy.including(isInWindow: window != nil, isSceneActive: isSceneActive, isCovered: isCovered).tiltMotion
    }
    
    private var visibleChat: (top: CGFloat, bottom: CGFloat) {
        LiveWallpaperLayout.visibleChat(canvasHeight: bounds.height,
                                        canvasGlobalTop: globalTop,
                                        composerGlobalTop: sendPulse?.composerTop,
                                        topInset: safeAreaInsets.top,
                                        bottomInset: safeAreaInsets.bottom,
                                        windowBottomInset: window?.safeAreaInsets.bottom)
    }
    
    private var pulseOrigin: SIMD2<Float> {
        guard let layout else { return .zero }
        let chat = visibleChat
        return layout.pulseOrigin(visibleTop: chat.top, visibleBottom: chat.bottom)
    }
    
    /// iOS does not allow GPU work in the background. Inactive foreground scenes can still render.
    private var canUseGPU: Bool {
        switch window?.windowScene?.activationState {
        case .foregroundActive, .foregroundInactive: true
        default: false
        }
    }
    
    private var isCoveredInUIKit: Bool {
        let chat = visibleChat
        return isUnderAnotherScreen || !LiveWallpaperLayout.showsChat(visibleTop: chat.top, visibleBottom: chat.bottom)
    }
    
    init(artwork: ChatArtwork, parallax: WallpaperParallax?, plate: LiveWallpaperPlate?, pipelines: LiveWallpaperPipelines = .shared) {
        self.artwork = artwork
        self.parallax = parallax
        self.plate = plate
        self.pipelines = pipelines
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
        self.layout = layout
        metalView.frame = layout.rect
        metalView.drawableSize = layout.drawableSize
        loadPlate()
        requestPausedFrame()
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        isSceneActive = window?.windowScene?.activationState == .foregroundActive
        updatePlateAppearance()
        setNeedsLayout()
        applyMotion()
    }
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { }
    
    func draw(in view: MTKView) {
        let currentMotion = motion
        guard currentMotion != .still, window != nil, let pipeline, let layout, let commandQueue = LiveWallpaperShader.commandQueue else {
            return
        }
        guard canUseGPU else {
            if needsPausedFrame {
                hideFrame()
            }
            return
        }
        
        let now = CACurrentMediaTime()
        let animates = currentMotion == .animating
        if animates {
            clock.start(at: now)
        }
        
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }
        
        pass.colorAttachments[0].loadAction = .dontCare
        let uniforms = LiveWallpaperUniforms.frame(in: layout,
                                                   origin: pulseOrigin,
                                                   tilt: parallax?.appliedTilt ?? .zero,
                                                   isDark: drawsDark,
                                                   time: clock.time(at: now),
                                                   pulse: Float(sendPulse?.value(at: now) ?? 0),
                                                   animates: animates)
        LiveWallpaperShader.encode(pipeline,
                                   uniforms: uniforms,
                                   plate: plate?.texture,
                                   pass: pass,
                                   scissor: layout.scissor.map { MTLScissorRect($0) },
                                   into: commandBuffer)
        
        let generation = frameGeneration
        let run = animates ? watchdogRun : nil
        commandBuffer.addCompletedHandler { [weak self] buffer in
            let isComplete = buffer.status == .completed
            let gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
            let end = buffer.gpuEndTime
            Task { @MainActor in
                self?.frameDidComplete(isComplete: isComplete, generation: generation, watchdogRun: run, gpuTime: gpuTime, end: end)
            }
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        lastPulse = uniforms.pulse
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
    
    /// The system takes snapshots of backgrounded apps in both appearances. While the scene is inactive, hide the frame and keep its plate.
    private func updatePlateAppearance() {
        guard plate != nil else { return }
        if drawsDark != isDark, isSceneActive || layout == nil {
            drawsDark = isDark
            hideFrame()
            clock = LiveWallpaperClock(stillTime: artwork.stillTime ?? 0)
            loadPlate()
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
            let wasAnimating = !metalView.isPaused
            clock.pause(at: CACurrentMediaTime())
            watchdog.restart()
            watchdogRun += 1
            metalView.isPaused = true
            metalView.enableSetNeedsDisplay = true
            if motion == .still {
                // The plate can fail after the first frame.
                hideFrame()
            } else if wasAnimating, lastPulse > 0 {
                // Render the paused frame without the pulse immediately because the scene may be entering the background.
                needsPausedFrame = true
                if canUseGPU {
                    metalView.draw()
                } else {
                    hideFrame()
                }
            } else {
                drawPausedFrameIfNeeded()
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
        updatePlateAppearance()
        applyMotion()
    }
    
    private func requestPausedFrame() {
        needsPausedFrame = true
        drawPausedFrameIfNeeded()
    }
    
    private func drawPausedFrameIfNeeded() {
        guard needsPausedFrame, pipeline != nil, metalView.isPaused else { return }
        if canUseGPU {
            metalView.setNeedsDisplay()
        } else {
            hideFrame()
        }
    }
    
    private func hideFrame() {
        frameGeneration += 1
        hasDrawnFrame = false
        metalView.alpha = 0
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
            LiveWallpaperConditions.shared.reportSlowFrames()
        }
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
