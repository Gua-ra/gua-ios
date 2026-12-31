//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Case order defines the picker order. Raw values are wire IDs and must remain stable.
nonisolated enum ChatBubbleColor: String, CaseIterable, Identifiable {
    case standard
    case green
    case teal
    case blue
    case purple
    case pink
    case orange
    case yellow
    case graphite
    
    var id: String {
        rawValue
    }
    
    var name: String {
        switch self {
        case .standard: UntranslatedL10n.guaChatThemeBubbleStandard
        case .green: UntranslatedL10n.guaChatThemeBubbleGreen
        case .teal: UntranslatedL10n.guaChatThemeBubbleTeal
        case .blue: UntranslatedL10n.guaChatThemeBubbleBlue
        case .purple: UntranslatedL10n.guaChatThemeBubblePurple
        case .pink: UntranslatedL10n.guaChatThemeBubblePink
        case .orange: UntranslatedL10n.guaChatThemeBubbleOrange
        case .yellow: UntranslatedL10n.guaChatThemeBubbleYellow
        case .graphite: UntranslatedL10n.guaChatThemeBubbleGraphite
        }
    }
    
    /// No Increase Contrast variants are needed because the text contrast matches that of the standard bubble.
    var hex: (light: UInt32, dark: UInt32)? {
        switch self {
        case .standard: nil
        case .green: (0xD9F4DD, 0x173826)
        case .teal: (0xD3F1EC, 0x123A38)
        case .blue: (0xDCE8FA, 0x18304F)
        case .purple: (0xE8E0F8, 0x30264D)
        case .pink: (0xF9DDE8, 0x4A1F36)
        case .orange: (0xFBE4D0, 0x4A2B14)
        case .yellow: (0xF7F0CC, 0x3F3612)
        case .graphite: (0xE1E4E9, 0x2F333A)
        }
    }
}

nonisolated struct ChatBubblePair: Hashable {
    static let standard = ChatBubblePair(.standard)
    
    let bubble: ChatBubbleColor
    let bubbleDark: ChatBubbleColor?
    
    init(_ bubble: ChatBubbleColor, dark: ChatBubbleColor? = nil) {
        self.bubble = bubble
        bubbleDark = bubble == .standard || dark == .standard || dark == bubble ? nil : dark
    }
    
    func shown(in colorScheme: ColorScheme) -> ChatBubbleColor {
        colorScheme == .dark ? bubbleDark ?? bubble : bubble
    }
    
    func name(in colorScheme: ColorScheme) -> String {
        shown(in: colorScheme).name
    }
    
    @MainActor var outgoingColor: Color {
        guard let light = bubble.hex, let dark = (bubbleDark ?? bubble).hex else { return .compound._bgBubbleOutgoing }
        return Color(UIColor { traits in
            UIColor(chatBackgroundHex: traits.userInterfaceStyle == .dark ? dark.dark : light.light)
        })
    }
}

nonisolated enum ChatIncomingBubble {
    static func isWhite(isOnWallpaper: Bool, colorScheme: ColorScheme) -> Bool {
        isOnWallpaper && colorScheme == .light
    }
    
    @MainActor static func color(isWhite: Bool) -> Color {
        isWhite ? .white : .compound._bgBubbleIncoming
    }
}

extension EnvironmentValues {
    @Entry var chatBubbleColor = ChatBubblePair.standard
    @Entry var isInWhiteIncomingBubble = false
}

extension View {
    func chatTheme(_ theme: ChatTheme) -> some View {
        environment(\.chatBackgroundActive, !theme.wallpaper.isNone)
            .environment(\.chatBubbleColor, theme.bubbles)
    }
    
    /// Apply after any clip shape. Clipping would otherwise cut off the shadow.
    func chatIncomingBubbleShadow(isShown: Bool = true) -> some View {
        shadow(color: isShown ? .black.opacity(0.13) : .clear, radius: 0.5, y: 1)
    }
}
