//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import SwiftUI

extension EnvironmentValues {
    @Entry var playsAnimatedImages = true
}

extension AppCoordinatorProtocol {
    var guaAppSettings: AppSettings? {
        nil
    }
}

extension View {
    /// Apply at the root of each window group. SwiftUI does not share environment values between windows.
    @ViewBuilder
    func playsAnimatedImages(following appSettings: AppSettings?) -> some View {
        if let appSettings {
            modifier(AnimatedImageAutoplayModifier(appSettings: appSettings))
        } else {
            self
        }
    }
}

private struct AnimatedImageAutoplayModifier: ViewModifier {
    let appSettings: AppSettings
    
    @State private var playsAnimatedImages: Bool
    
    init(appSettings: AppSettings) {
        self.appSettings = appSettings
        // The publisher emits only after the first frame, which would otherwise animate regardless of the setting.
        _playsAnimatedImages = State(initialValue: appSettings.guaPlayGifsAutomatically)
    }
    
    func body(content: Content) -> some View {
        content
            .environment(\.playsAnimatedImages, playsAnimatedImages)
            .onReceive(appSettings.guaPlayGifsAutomaticallyPublisher) { playsAnimatedImages = $0 }
    }
}
