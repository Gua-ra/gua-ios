//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Compound
import SwiftUI

struct AnimatedImageBadge: View {
    @Environment(\.playsAnimatedImages) private var playAnimatedImages
    
    var body: some View {
        if !playAnimatedImages {
            Text(L10n.commonGif)
                .font(.compound.bodyXSSemibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.black.opacity(0.6), in: .capsule)
                .padding(8)
                .accessibilityHidden(true)
        }
    }
}

/// A hidden sticker shows only its cover, so the badge waits until the sticker is shown.
struct StickerAnimatedImageBadge: View {
    let isAnimated: Bool
    
    @Environment(\.shouldAutomaticallyLoadImages) private var isShown
    
    var body: some View {
        if isAnimated, isShown {
            AnimatedImageBadge()
        }
    }
}
