//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import CoreGraphics

/// The panel opens at 60% of the screen, or at the keyboard's last height when that is taller, and expands to 85%.
struct ExpressionPanelHeights: Equatable {
    static let openingFraction: CGFloat = 0.6
    static let expandedFraction: CGFloat = 0.85
    static let closingDistance: CGFloat = 40
    
    /// Heights above the bottom safe area, which the panel's background extends into.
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
    
    /// `shownHeight` is the panel's height on the screen, rounded to whole pixels. The keyboard can make it lower than the presentation's own height.
    func presentation(afterDragging presentation: ExpressionPanelPresentation, from shownHeight: CGFloat, downBy translation: CGFloat) -> ExpressionPanelPresentation {
        let settled = self.presentation(afterDraggingTo: shownHeight - translation)
        guard shownHeight < height(for: presentation) - 1 else { return settled }
        guard translation > Self.closingDistance else { return presentation }
        // Without room for the opening height both presentations look the same, so the drag can only mean closing.
        return shownHeight < opening - 1 ? .hidden : settled
    }
}
