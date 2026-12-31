//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import CoreGraphics

struct ExpressionPanelHeights: Equatable {
    static let openingFraction: CGFloat = 0.6
    static let expandedFraction: CGFloat = 0.85
    static let closingDistance: CGFloat = 40
    
    /// Excludes the bottom safe area inset.
    let opening: CGFloat
    let expanded: CGFloat
    
    init(screenHeight: CGFloat, keyboardHeight: CGFloat?, bottomInset: CGFloat) {
        opening = max(screenHeight * Self.openingFraction, keyboardHeight ?? 0) - bottomInset
        expanded = max(screenHeight * Self.expandedFraction - bottomInset, opening)
    }
    
    func presentation(afterDraggingTo height: CGFloat) -> ExpressionPanelPresentation {
        if height < opening - Self.closingDistance {
            .hidden
        } else if height > (opening + expanded) / 2 {
            .expanded
        } else {
            .compact
        }
    }
    
    func height(for presentation: ExpressionPanelPresentation) -> CGFloat {
        presentation == .expanded ? expanded : opening
    }
    
    /// `shownHeight` can be smaller than the presentation's height while the keyboard is open. The 1 pt tolerance absorbs pixel rounding.
    func presentation(afterDragging presentation: ExpressionPanelPresentation, from shownHeight: CGFloat, downBy translation: CGFloat) -> ExpressionPanelPresentation {
        let settled = self.presentation(afterDraggingTo: shownHeight - translation)
        guard shownHeight < height(for: presentation) - 1 else { return settled }
        guard translation > Self.closingDistance else { return presentation }
        // Below the opening height, compact and expanded are indistinguishable, and a downward drag closes the panel.
        return shownHeight < opening - 1 ? .hidden : settled
    }
}
