//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

extension EnvironmentValues {
    @Entry var loadsBothChatPhotoFiles = false
}

struct ChatArtworkView: View {
    let artwork: ChatArtwork
    var parallax: WallpaperParallax?
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.loadsBothChatPhotoFiles) private var loadsBothPhotoFiles
    
    @State private var loadedImage: UIImage?
    
    var body: some View {
        if let parallax {
            GeometryReader { geometry in
                let layout = WallpaperStillLayout(viewSize: geometry.size)
                let canvas = layout.canvasRect(at: .zero)
                
                still(canvasSize: canvas.size)
                    .frame(width: canvas.width, height: canvas.height)
                    .modifier(WallpaperParallaxOffset(parallax: parallax, layout: layout))
            }
            .clipped()
        } else {
            GeometryReader { geometry in
                still(canvasSize: geometry.size)
            }
        }
    }
    
    private func still(canvasSize: CGSize) -> some View {
        let request = ChatArtworkLoader.request(for: artwork, colorScheme: colorScheme, filling: canvasSize, displayScale: displayScale)
        let image = ChatArtworkLoader.cachedImage(for: request) ?? loadedImage
        let fallback = artwork.fallbackPreset.fill(for: colorScheme)
        
        // Drawing the grain in the same canvas avoids compositing a separate blend layer on every scrolled frame.
        return Canvas { context, size in
            context.drawChatBackgroundFill(fallback, size: size)
            if let image {
                let rect = ChatBackgroundPhotoLayout.rect(of: ChatArtwork.pixelSize,
                                                          filling: size,
                                                          alignX: artwork.anchor.x,
                                                          alignY: artwork.anchor.y)
                context.draw(Image(uiImage: image).interpolation(.high), in: rect)
            }
            context.drawChatBackgroundGrain(size: size)
        }
        .task(id: request) {
            guard request.maxPixelSize > 0, let image = await ChatArtworkLoader.loadImage(for: request) else { return }
            loadedImage = image
            
            guard loadsBothPhotoFiles, artwork.isPhoto, artwork.hasDarkFile else { return }
            let otherRequest = ChatArtworkLoader.request(for: artwork,
                                                         colorScheme: colorScheme == .dark ? .light : .dark,
                                                         filling: canvasSize,
                                                         displayScale: displayScale)
            _ = await ChatArtworkLoader.loadImage(for: otherRequest)
        }
    }
}

/// Reads `tilt` in a separate modifier to avoid re-rendering the canvas on every change.
private struct WallpaperParallaxOffset: ViewModifier {
    let parallax: WallpaperParallax
    let layout: WallpaperStillLayout
    
    func body(content: Content) -> some View {
        let canvas = layout.canvasRect(at: parallax.tilt)
        content.offset(x: canvas.minX, y: canvas.minY)
    }
}

struct ChatArtworkLiveBadge: View {
    var body: some View {
        Text(UntranslatedL10n.guaChatThemeLiveBadge)
            .font(.compound.bodyXSSemibold)
            .foregroundStyle(.compound.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .legibilityCapsule()
            .environment(\.chatBackgroundActive, true)
    }
}

extension GraphicsContext {
    /// Adds one or two levels of noise to reduce banding in gradients.
    func drawChatBackgroundGrain(size: CGSize) {
        guard let tile = ChatArtworkLoader.grainTile else { return }
        var context = self
        context.blendMode = .softLight
        context.opacity = 0.08
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .tiledImage(Image(decorative: tile, scale: environment.displayScale)))
    }
}
