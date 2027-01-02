//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Metal
import SwiftUI
import Testing

final class TestWindows {
    private var windows: [UIWindow] = []
    
    isolated deinit {
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.rootViewController = nil
            window.isHidden = true
        }
    }
    
    @discardableResult
    func show(_ controller: UIViewController, style: UIUserInterfaceStyle = .unspecified) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.updateTraitsIfNeeded()
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        windows.append(window)
        return window
    }
}

func makeTestPlate(_ file: String, maxPixelSize: Int) async throws -> MTLTexture {
    let url = try #require(Bundle(for: TestWindows.self).url(forResource: file, withExtension: nil))
    return try await LiveWallpaperShader.makePlate(from: url, maxPixelSize: maxPixelSize, device: #require(LiveWallpaperShader.device))
}

func makePlateTestPipeline() async throws -> MTLRenderPipelineState {
    let url = try #require(Bundle(for: TestWindows.self).url(forResource: "plate-test.msl", withExtension: nil))
    return try await LiveWallpaperShader.makePipeline(from: url, device: #require(LiveWallpaperShader.device))
}

func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(condition())
}

extension UIView {
    var liveTiles: [LiveThumbnailUIView] {
        subviews.flatMap { ($0 as? LiveThumbnailUIView).map { [$0] } ?? $0.liveTiles }
    }
    
    var scrollViewCount: Int {
        sequence(first: self, next: \.superview).count { $0 is UIScrollView }
    }
}
