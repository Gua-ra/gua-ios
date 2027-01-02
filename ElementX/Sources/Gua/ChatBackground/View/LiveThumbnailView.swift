//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Metal
import SwiftUI

struct LiveThumbnailView: UIViewRepresentable {
    let artwork: ChatArtwork
    let isDark: Bool
    let thumbnails: LiveThumbnails
    
    func makeUIView(context: Context) -> LiveThumbnailUIView {
        LiveThumbnailUIView(artwork: artwork, thumbnails: thumbnails, plate: LiveWallpaperPlate(artwork: artwork))
    }
    
    func updateUIView(_ view: LiveThumbnailUIView, context: Context) {
        view.isDark = isDark
    }
}

final class LiveThumbnailUIView: UIView {
    var isDark = false {
        didSet {
            surface?.isHidden = isInOtherAppearance
        }
    }
    
    private let artwork: ChatArtwork
    private let thumbnails: LiveThumbnails
    private let plate: LiveWallpaperPlate?
    private let pipelines: LiveWallpaperPipelines
    private var layout: LiveWallpaperLayout?
    var clock: LiveWallpaperClock
    private var startTask: Task<Void, Never>?
    private var pipeline: MTLRenderPipelineState?
    private var drawsDark = false
    private(set) var surface: UIView?
    
    var isStopped: Bool {
        startTask == nil
    }
    
    var isReady: Bool {
        pipeline != nil && (plate == nil || plate?.texture != nil)
    }
    
    var isStarting: Bool {
        !isStopped && !isReady
    }
    
    /// The system takes snapshots of backgrounded apps in both appearances.
    /// The frame is hidden immediately but not discarded until the next tick.
    var isInOtherAppearance: Bool {
        !isStopped && drawsDark != isDark
    }
    
    var isSceneActive: Bool {
        window?.windowScene?.activationState == .foregroundActive
    }
    
    /// Tiles force a left-to-right layout. Use the window for the gallery's layout direction.
    var isInRightToLeftWindow: Bool {
        window?.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }
    
    var placement: LiveThumbnailPlacement {
        let frame = convert(bounds, to: nil)
        var viewport = window?.bounds ?? .zero
        var visibleFrame = frame.intersection(viewport)
        for ancestor in sequence(first: self as UIView, next: \.superview) {
            if ancestor.isHidden {
                // Lists keep reusable cells hidden at their last position.
                visibleFrame = .null
            } else if ancestor is UIScrollView {
                viewport = ancestor.convert(ancestor.bounds.inset(by: ancestor.safeAreaInsets), to: nil)
                visibleFrame = visibleFrame.intersection(viewport)
            } else if ancestor.clipsToBounds {
                visibleFrame = visibleFrame.intersection(ancestor.convert(ancestor.bounds, to: nil))
            }
        }
        return LiveThumbnailPlacement(frame: frame, visibleFrame: visibleFrame, viewport: viewport)
    }
    
    init(artwork: ChatArtwork, thumbnails: LiveThumbnails, plate: LiveWallpaperPlate?, pipelines: LiveWallpaperPipelines = .shared) {
        self.artwork = artwork
        self.thumbnails = thumbnails
        self.plate = plate
        self.pipelines = pipelines
        clock = LiveWallpaperClock(stillTime: artwork.stillTime ?? 0, framesPerSecond: LiveThumbnails.framesPerSecond)
        super.init(frame: .zero)
        
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        thumbnails.remove(self)
        stop()
        if window != nil {
            thumbnails.add(self)
        }
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayout()
    }
    
    func updateLayout() {
        let layout = LiveWallpaperLayout(artwork: artwork,
                                         viewSize: bounds.size,
                                         displayScale: traitCollection.displayScale,
                                         resolution: thumbnails.conditions.thumbnailQuality.resolution)
        guard layout != self.layout else { return }
        self.layout = layout
        if !isStopped {
            prepare(for: layout)
        }
    }
    
    func start() {
        updateLayout()
        guard let layout else { return }
        drawsDark = isDark
        prepare(for: layout)
        startTask = Task { [weak self, artwork, pipelines] in
            let pipeline = await pipelines.pipeline(for: artwork, isUrgent: false)
            guard !Task.isCancelled else { return }
            self?.pipeline = pipeline
        }
    }
    
    func pause(at time: TimeInterval) {
        clock.pause(at: time)
    }
    
    func stop() {
        startTask?.cancel()
        startTask = nil
        pipeline = nil
        plate?.release()
        surface?.removeFromSuperview()
        surface = nil
        clock = LiveWallpaperClock(stillTime: artwork.stillTime ?? 0, framesPerSecond: LiveThumbnails.framesPerSecond)
    }
    
    /// Callers must show the returned surface only after the command buffer completes. The buffer is not created when no drawable is available.
    func drawFrame(at now: TimeInterval, into commandBuffer: () -> MTLCommandBuffer?) -> (surface: UIView, opacity: CGFloat)? {
        guard let pipeline, let layout, let surface,
              let drawable = (surface.layer as? CAMetalLayer)?.nextDrawable(),
              let commandBuffer = commandBuffer() else {
            return nil
        }
        clock.advance(to: now)
        
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        LiveWallpaperShader.encode(pipeline,
                                   uniforms: .frame(in: layout, origin: .zero, isDark: drawsDark, time: clock.time(at: now), pulse: 0, animates: true),
                                   plate: plate?.texture,
                                   pass: pass,
                                   scissor: layout.scissor.map { MTLScissorRect($0) },
                                   into: commandBuffer)
        commandBuffer.present(drawable)
        return (surface, CGFloat(clock.restartOpacity(at: now)))
    }
    
    private func prepare(for layout: LiveWallpaperLayout) {
        let surface = surface ?? LiveThumbnailSurface()
        surface.frame = layout.rect
        (surface.layer as? CAMetalLayer)?.drawableSize = layout.drawableSize
        if self.surface == nil {
            surface.alpha = 0
            addSubview(surface)
            self.surface = surface
        }
        plate?.load(isDark: drawsDark, size: layout.drawableSize)
    }
}

private final class LiveThumbnailSurface: UIView {
    override static var layerClass: AnyClass {
        CAMetalLayer.self
    }
    
    init() {
        super.init(frame: .zero)
        guard let layer = layer as? CAMetalLayer else { return }
        layer.device = LiveWallpaperShader.device
        layer.pixelFormat = LiveWallpaperShader.pixelFormat
        layer.framebufferOnly = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
