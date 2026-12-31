//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Compound
import Kingfisher
import SwiftUI

/// Must load through `GifProvider`. Other image loaders bypass the configured proxy.
struct GifImage: View {
    @Environment(\.playsAnimatedImages) private var playAnimatedImages
    @Environment(\.gifPreviewImages) private var previewImages
    
    let file: GifFile
    let provider: GifProvider
    
    var body: some View {
        Group {
            if let previewImage = previewImages[file.url] {
                Image(uiImage: previewImage)
                    .resizable()
            } else {
                KFAnimatedImage(source: .provider(GifDataProvider(url: file.url, provider: provider)))
                    .setProcessor(AnimatedImageProcessor())
                    .cacheMemoryOnly()
                    .configure { view in
                        view.autoPlayAnimatedImage = playAnimatedImages
                    }
                    .placeholder { Color.compound.bgSubtleSecondary }
                    // `configure` only runs when the view is created. Recreate the view when the setting changes.
                    .id(playAnimatedImages)
            }
        }
        .aspectRatio(CGFloat(max(file.width, 1)) / CGFloat(max(file.height, 1)), contentMode: .fit)
    }
}

extension EnvironmentValues {
    /// Rendered synchronously in previews because snapshots are taken before Kingfisher finishes loading.
    @Entry var gifPreviewImages: [URL: UIImage] = [:]
}

private nonisolated struct GifDataProvider: ImageDataProvider {
    let url: URL
    let provider: GifProvider
    
    var cacheKey: String {
        url.absoluteString
    }
    
    func data(handler: @escaping @Sendable (Result<Data, Error>) -> Void) {
        Task {
            await handler(provider.data(from: url).mapError { $0 as Error })
        }
    }
}
