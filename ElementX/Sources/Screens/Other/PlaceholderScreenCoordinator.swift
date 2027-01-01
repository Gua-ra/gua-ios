//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

class PlaceholderScreenCoordinator: CoordinatorProtocol {
    private let hideGradientBackground: Bool
    
    init(hideBrandChrome: Bool, hideGradientBackground: Bool = true) {
        self.hideGradientBackground = hideBrandChrome || hideGradientBackground
    }
    
    func toPresentable() -> AnyView {
        AnyView(PlaceholderScreen(hideGradientBackground: hideGradientBackground))
    }
}

/// The screen shown in split view when the detail has no content.
struct PlaceholderScreen: View {
    let hideGradientBackground: Bool
    
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if !hideGradientBackground {
                    PrivacyScreenBloom()
                }
            }
            .background()
            .backgroundStyle(.compound.bgCanvasDefault)
            .ignoresSafeArea(edges: .top) // Remain vertically centred even if there's a navigation bar.
            .ignoresSafeArea(.keyboard) // Specifically for the lock screen, but make sense everywhere.
    }
    
    @ViewBuilder
    private var content: some View {
        if hideGradientBackground {
            VStack(spacing: 16) {
                AppLogoTile(size: 96)
                
                Text(L10n.screenRoomlistEmptyMessage)
                    .font(.compound.bodyMD)
                    .foregroundColor(.compound.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        } else {
            AppLogoTile(size: 96)
        }
    }
}

/// GUA FORK: the app icon artwork with the corner radius of the home screen icon.
///
/// The tile has no entrance animation, because the app switcher captures the first frame of the privacy screen.
private struct AppLogoTile: View {
    let size: CGFloat
    
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
    }
    
    var body: some View {
        Image(asset: Asset.Images.appLogo)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay {
                shape
                    .inset(by: 0.25)
                    .stroke(.white.opacity(0.16), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.18), radius: size * 0.16, y: size * 0.07)
            .accessibilityHidden(true)
    }
}

/// GUA FORK: the soft halo behind the privacy screen's mark. Reuses the Compound "subtle" green
/// ramp that paints the home screen bloom, which keeps the locked app unmistakably Gua without
/// the off-brand teal launch gradient that the welcome screen has already moved away from.
private struct PrivacyScreenBloom: View {
    var body: some View {
        RadialGradient(gradient: .compound.subtle,
                       center: .center,
                       startRadius: 0,
                       endRadius: 280)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

struct PlaceholderScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        PlaceholderScreen(hideGradientBackground: false)
            .previewDisplayName("With chrome and background")
        
        PlaceholderScreen(hideGradientBackground: false)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .previewDisplayName("With chrome and background dark")
        
        PlaceholderScreen(hideGradientBackground: true)
            .previewDisplayName("With chrome and no background")
        
        NavigationSplitView {
            List {
                ForEach("Nothing to see here".split(separator: " "), id: \.self) { word in
                    Text(word)
                }
            }
        } detail: {
            PlaceholderScreen(hideGradientBackground: true)
        }
        .previewDisplayName("Split View")
        .previewInterfaceOrientation(.landscapeLeft)
    }
}
