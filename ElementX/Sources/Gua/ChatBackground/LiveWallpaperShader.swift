//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import ImageIO
import Metal

/// Mirrors `GuaWallpaperUniforms` in the `.msl` files: 40 bytes at fragment buffer 0.
nonisolated struct LiveWallpaperUniforms {
    var res: SIMD2<Float>
    var tilt: SIMD2<Float> = .zero
    /// Zero means the shader's default spot near the newest outgoing bubble.
    var origin: SIMD2<Float> = .zero
    var time: Float
    var dark: Float
    var pulse: Float
    var pad: Float = 0
}

nonisolated enum LiveWallpaperShader {
    enum Failure: Error {
        case missingSource(String)
        case missingFunction(String)
        case missingDevice
        case unreadablePlate(String)
    }
    
    /// Not sRGB, so values are stored as the shader computes them, as in WebGL.
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    static let device = MTLCreateSystemDefaultDevice()
    static let commandQueue = device?.makeCommandQueue()
    
    static func makePipeline(for artwork: ChatArtwork) async throws -> MTLRenderPipelineState {
        guard let device, commandQueue != nil else {
            throw Failure.missingDevice
        }
        guard let file = artwork.shaderFileName, let url = ChatArtworkLoader.url(for: file) else {
            throw Failure.missingSource(artwork.id)
        }
        return try await makePipeline(from: url, device: device)
    }
    
    /// Metal compiles on its own threads, so awaiting this blocks no thread during the compile.
    @concurrent static func makePipeline(from url: URL, device: MTLDevice) async throws -> MTLRenderPipelineState {
        let name = url.lastPathComponent
        let options = MTLCompileOptions()
        // Fast math moves some pixels up to 13 levels away from the goldens.
        options.mathMode = .safe
        options.mathFloatingPointFunctions = .precise
        let library = try await device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: options)
        
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = name
        descriptor.vertexFunction = library.makeFunction(name: "gua_wallpaper_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "gua_wallpaper_fragment")
        guard descriptor.vertexFunction != nil, descriptor.fragmentFunction != nil else {
            throw Failure.missingFunction(name)
        }
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        return try await device.makeRenderPipelineState(descriptor: descriptor)
    }
    
    /// Never larger than asked, since a bigger picture shimmers in a small frame. Holds the stored values, top row first, as
    /// the shaders expect. Not through `MTKTextureLoader`, which mixes up the channels of an image decoded to a size.
    @concurrent static func makePlate(from url: URL, maxPixelSize: Int, device: MTLDevice) async throws -> sending MTLTexture {
        // Another request can replace this one while it waits for a thread.
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = ChatBackgroundImageProcessor.uprightImage(from: source, maxPixelSize: maxPixelSize),
              // In the picture's own colour space, so nothing is converted.
              let colorSpace = image.colorSpace,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let pixels = context.data else {
            throw Failure.unreadablePlate(url.lastPathComponent)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw Failure.unreadablePlate(url.lastPathComponent)
        }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: context.bytesPerRow)
        return texture
    }
    
    static func encode(_ pipeline: MTLRenderPipelineState,
                       uniforms: LiveWallpaperUniforms,
                       plate: MTLTexture? = nil,
                       pass: MTLRenderPassDescriptor,
                       scissor: MTLScissorRect? = nil,
                       into commandBuffer: MTLCommandBuffer) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        if let scissor {
            encoder.setScissorRect(scissor)
        }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LiveWallpaperUniforms>.stride, index: 0)
        if let plate {
            encoder.setFragmentTexture(plate, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

/// Each artwork's pipeline, compiled once and kept for the app's lifetime. One compiles at a time.
final class LiveWallpaperPipelines {
    static let shared = LiveWallpaperPipelines()
    
    private let conditions: LiveWallpaperConditions
    private let compile: (ChatArtwork) async throws -> MTLRenderPipelineState
    /// Holds nil for an artwork that failed, which is never tried again.
    private var finished: [ChatArtwork: MTLRenderPipelineState?] = [:]
    private var queue: [ChatArtwork] = []
    private var compiling: ChatArtwork?
    private var waiting: [ChatArtwork: [CheckedContinuation<MTLRenderPipelineState?, Never>]] = [:]
    
    init(conditions: LiveWallpaperConditions = .shared,
         compile: @escaping (ChatArtwork) async throws -> MTLRenderPipelineState = LiveWallpaperShader.makePipeline(for:)) {
        self.conditions = conditions
        self.compile = compile
    }
    
    /// A tile isn't urgent, so the chat and the theme preview go ahead of it.
    func pipeline(for artwork: ChatArtwork, isUrgent: Bool = true) async -> MTLRenderPipelineState? {
        if let pipeline = finished[artwork] {
            return pipeline
        }
        
        return await withCheckedContinuation { continuation in
            waiting[artwork, default: []].append(continuation)
            if artwork != compiling, isUrgent || !queue.contains(artwork) {
                queue.removeAll { $0 == artwork }
                queue.insert(artwork, at: isUrgent ? 0 : queue.endIndex)
            }
            compileNext()
        }
    }
    
    private func compileNext() {
        guard compiling == nil, !queue.isEmpty else { return }
        let artwork = queue.removeFirst()
        compiling = artwork
        
        Task(priority: .userInitiated) {
            var pipeline: MTLRenderPipelineState?
            do {
                pipeline = try await compile(artwork)
            } catch {
                MXLog.error("The live wallpaper \(artwork.id) shows its still: \(error)")
                conditions.reportUnavailable(artwork)
            }
            
            finished.updateValue(pipeline, forKey: artwork)
            compiling = nil
            waiting.removeValue(forKey: artwork)?.forEach { $0.resume(returning: pipeline) }
            compileNext()
        }
    }
}
