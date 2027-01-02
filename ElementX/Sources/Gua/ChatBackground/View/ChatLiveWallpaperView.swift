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
    /// Set only in the chat and the theme preview; elsewhere an artwork shows its still.
    @Entry var chatWallpaperComposer: ChatWallpaperComposer?
    /// A full-screen call hides the chat without presenting over it, so the cover check can't see it.
    @Entry var isChatHiddenByOverlay = false
}

extension View {
    /// Lets the live wallpaper pause once this view's top edge reaches the top bar.
    func reportsChatWallpaperComposerTop(to composer: ChatWallpaperComposer) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composer.top = $0 }
    }
}

/// Shared per room, as the chat's wallpaper and its composer are separate views.
final class ChatWallpaperComposer {
    private static var rooms: [String: ChatWallpaperComposer] = [:]
    
    /// The top edge of the composer, or of the theme preview's controls, in SwiftUI's global space.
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

/// The still, moved by the tilt, with a live artwork's shader drawn over it once its first frame is ready.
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
    
    /// Off in previews and tests, so snapshots never depend on a running clock.
    static var isEnabled: Bool {
        !ProcessInfo.isRunningTests && !ProcessInfo.isXcodePreview
    }
    
    var body: some View {
        let policy = conditions.policy(for: artwork, isOnScreen: isOnScreen, isCovered: isHiddenByOverlay, reducesMotion: reducesMotion)
        // Where tilt is supported the still stays oversized even when the tilt stops, so its framing never jumps.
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
    
    /// Where motion stops, the last live frame fades into the still, unless Reduce Motion is on. Motion that starts
    /// doesn't animate, so a new view is laid out at once.
    static func overlayAnimation(isShown: Bool, reducesMotion: Bool) -> Animation? {
        isShown || reducesMotion ? nil : .easeInOut(duration: LiveWallpaperClock.restartFade)
    }
    
    /// Eases the still back to rest from the last applied tilt once a live frame has faded, or snaps there under Reduce Motion.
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
        // An ease in this update would start where the still was hidden, not where the last frame was drawn.
        Task {
            withAnimation(.easeOut(duration: 0.3).delay(artwork.isLive ? LiveWallpaperClock.restartFade : 0)) {
                parallax.tilt = .zero
            }
        }
    }
}

/// The live frame covers the still's whole aspect-fill rect, so its first frame matches the still. It depends on the view
/// size alone, so the keyboard never moves the picture.
struct LiveWallpaperLayout: Equatable {
    /// Caps the drawable at this multiple of the visible area, so a wide view never holds a huge, mostly hidden one.
    static let maximumAreaRatio: CGFloat = 2
    /// Any less and the composer has reached the top bar, give or take rounding.
    static let minimumVisibleChatHeight: CGFloat = 4
    
    let viewSize: CGSize
    /// The still's rect at rest; it overflows the view on one axis, or on every side where the artwork tilts.
    let rect: CGRect
    let drawableSize: CGSize
    /// The drawable's pixels that can be seen plus one all round, so scaling up never blends in a pixel that was not drawn.
    let scissor: CGRect?
    
    /// The part of the rect the view shows, in 0...1 on each axis.
    var shownShare: CGRect? {
        let shown = CGRect(origin: .zero, size: viewSize).intersection(rect)
        guard !shown.isEmpty, rect.width > 0, rect.height > 0 else { return nil }
        return CGRect(x: (shown.minX - rect.minX) / rect.width,
                      y: (shown.minY - rect.minY) / rect.height,
                      width: shown.width / rect.width,
                      height: shown.height / rect.height)
    }
    
    /// `resolution` is the share of the display's pixels drawn on each side.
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
    
    /// The visible chat's unclamped edges in the canvas: from the top inset down to the composer, or to the home indicator
    /// until both global tops are known.
    static func visibleChat(canvasHeight: CGFloat,
                            canvasGlobalTop: CGFloat?,
                            composerGlobalTop: CGFloat?,
                            topInset: CGFloat,
                            bottomInset: CGFloat,
                            windowBottomInset: CGFloat?) -> (top: CGFloat, bottom: CGFloat) {
        if let canvasGlobalTop, let composerGlobalTop {
            return (topInset, composerGlobalTop - canvasGlobalTop)
        }
        // The window's inset is the home indicator alone; the canvas's own can also hold the keyboard.
        return (topInset, canvasHeight - min(bottomInset, windowBottomInset ?? 0))
    }
    
    static func showsChat(visibleTop: CGFloat, visibleBottom: CGFloat) -> Bool {
        visibleBottom - visibleTop >= minimumVisibleChatHeight
    }
}

/// What a frame drew. It shows until the next one, stretched into the rect of any layout that came meanwhile.
struct LiveWallpaperFrame: Equatable {
    let layout: LiveWallpaperLayout
    /// Nil where the whole drawable was drawn.
    let scissor: CGRect?
    let isDark: Bool
    let time: Float
    /// Shown with the Core Animation transaction it was drawn in, rather than as soon as the GPU is done.
    var isShownWithTransaction = false
    
    /// Every rect has the artwork's proportions, so stretching only scales the frame; filtering it reads half a pixel past
    /// what the view shows.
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
    /// A held frame never shows the pulse but keeps its tilt.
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

/// Draws the shader in exactly the still's rect and drives the tilt; a static artwork only tilts.
final class ChatLiveWallpaperUIView: UIView, MTKViewDelegate {
    /// Polled, since presentations, hidden windows and the composer's position post no notification.
    static let coverCheckInterval: TimeInterval = 0.25
    
    var composer: ChatWallpaperComposer?
    var globalTop: CGFloat?
    /// How long frames draw their whole drawable after a size change, which UIKit may animate. A longer UIKit animation
    /// extends it.
    var resizeDuration: TimeInterval = 0.5
    /// How long the view presents no frame on its own after the system changes the appearance. The system can hold the
    /// transaction of that change while it pictures the screen for its fade, and a frame presented on its own would show
    /// before the rest of the change.
    var appearanceHold: TimeInterval = 0.5
    
    var isDark = false {
        didSet {
            guard isDark != oldValue else { return }
            updateAppearance()
            applyMotion()
        }
    }
    
    /// SwiftUI's policy, which can't see the scene's state or what UIKit presents over the chat.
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
    /// The appearance all frames are drawn in, which is also the plate's.
    private var drawsDark = false
    var clock: LiveWallpaperClock
    var watchdog = WallpaperFrameWatchdog()
    /// Bumped on every pause, so frames drawn before it never reach the watchdog.
    private var watchdogRun = 0
    /// Not `scenePhase`, which only a SwiftUI scene keeps up to date.
    private var isSceneActive = false
    /// From the moment the scene starts entering the foreground until it is in the background.
    private var isSceneInForeground = false
    /// SwiftUI fades out a view once Low Power Mode, heat or slow frames stop motion, without passing it the policy that
    /// says so. Cleared again with the conditions, as SwiftUI keeps this view when they clear during the fade or while
    /// another screen covers the chat.
    private var isStoppedByDevice = false
    private var isCovered = false
    private var coverCheck: Timer?
    private var cancellables = Set<AnyCancellable>()
    private(set) var hasDrawnFrame = false
    private(set) var drawnFrame: LiveWallpaperFrame?
    /// Frames draw their whole drawable until then.
    private var resizeEnd: TimeInterval = 0
    /// Below 1 while the wallpaper fades through the still where its time restarts.
    private var frameOpacity: CGFloat = 1
    /// Bumped when the frame is hidden, so a frame drawn earlier never shows it again.
    private var frameGeneration = 0
    /// A paused view draws a fresh frame once the GPU may be used.
    private var needsPausedFrame = true
    private var appearanceHoldEnd: TimeInterval = 0
    /// The window's appearance as last seen, which tells the system's changes from the preview's. A new window and scene
    /// changes refresh it, as a change applied then came without the system's fade.
    private var windowStyle = UIUserInterfaceStyle.unspecified
    /// The last frame presented on its own until the GPU is done with it. Its drawable is presented once it is scheduled,
    /// with the transaction if the layer asks for that by then.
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
    
    /// The conditions that stop every live wallpaper, as SwiftUI's policy takes them from the same object.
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
    
    /// Apps must not use the GPU in the background, but an inactive scene (Control Center, the app switcher) still may.
    private var canUseGPU: Bool {
        window != nil && isSceneInForeground
    }
    
    /// A composer up at the top bar leaves no chat to see.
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
            // The new size shows pixels the last frame never drew, so it takes effect together with a whole frame.
            drawWithTransaction()
            if drawnFrame?.layout != layout {
                // At once, as a fade would show those pixels; the still shows until a frame at this size is ready.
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
        // A frame asked for without the GPU is drawn once it may be used again.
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
            // Only for a frame that is drawn, so the first one shows the still's time.
            clock.advance(to: now)
        }
        
        // Every pixel that can be seen is drawn, so there is nothing to load or clear.
        pass.colorAttachments[0].loadAction = .dontCare
        // While UIKit animates a size change it stretches the frame through sizes that show more than the scissor keeps.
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
            // The still doesn't follow the tilt while the frame covers it.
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
        // Hidden until the first frame is ready, so the still shows meanwhile.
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
    
    /// The system pictures a backgrounded app in both appearances, so a frame in the other appearance is only hidden, with
    /// its time, until it can be drawn again: with a plate once the scene is active, otherwise once the GPU may be used.
    private func updateAppearance() {
        guard artwork.isLive else { return }
        // Without a layout nothing was drawn or asked for yet.
        if drawsDark != isDark, layout == nil || (plate == nil ? canUseGPU : isSceneActive) {
            drawsDark = isDark
            if let window, window.traitCollection.userInterfaceStyle != windowStyle {
                windowStyle = window.traitCollection.userInterfaceStyle
                holdOwnFrames()
            }
            if plate == nil {
                // The first frame in the new appearance shows with the rest of the change, as does a hidden frame again.
                drawWithTransaction()
                if drawnFrame?.isDark != drawsDark {
                    // Where no frame could be drawn, any frame in the old appearance gives way to the still with the change.
                    UIView.performWithoutAnimation {
                        hideFrame()
                    }
                    requestPausedFrame()
                }
            } else {
                // The shader needs the other appearance's picture, so the still shows until it is ready.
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
        // Nothing draws until the pipeline is ready, and a static artwork never gets one.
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
                // A plate can fail after the first frame. Any other stop keeps the frame for SwiftUI to fade into the still.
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
        // While a live frame covers the still, moving the still would only cost redraws.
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
    
    /// Without the GPU the request waits, and the held frame shows meanwhile unless it no longer fits the view.
    private func drawPausedFrameIfNeeded() {
        guard needsPausedFrame, pipeline != nil, metalView.isPaused, canUseGPU else { return }
        metalView.setNeedsDisplay()
    }
    
    /// Draws a frame that UIKit shows with the current transaction, together with the change that needs it.
    private func drawWithTransaction() {
        // Otherwise a frame of the loop still to be presented would be presented with a transaction too, maybe after this one.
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
            // A paused frame asked for meanwhile is drawn now.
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
        // A view leaving its window may be removed for a still condition, whose ease to rest this would cut short.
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
            // Called before the change is made.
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
    /// The app lock screen hides the window; sheets, covers, menus and alerts present over this view's controller or an ancestor.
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
