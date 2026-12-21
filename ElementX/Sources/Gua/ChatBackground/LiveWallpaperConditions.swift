//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// What the device can draw the live tiles at.
nonisolated enum LiveThumbnailQuality {
    case full
    case half
    /// No tile moves.
    case still
    
    /// The share of the tile's pixels drawn on each side.
    var resolution: CGFloat {
        self == .full ? 1 : 0.5
    }
}

/// The device-wide inputs to `WallpaperMotionPolicy`.
@Observable
final class LiveWallpaperConditions {
    static let shared = LiveWallpaperConditions()
    
    private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var thermalState = ProcessInfo.processInfo.thermalState
    /// Latched by any frame watchdog: every live wallpaper then stays still until the app restarts.
    private(set) var hasSlowFrames = false
    /// Steps down the same way, for the gallery's and the picker's tiles alone.
    private(set) var thumbnailQuality = LiveThumbnailQuality.full
    private(set) var unavailableArtworks: Set<ChatArtwork> = []
    
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    
    init() {
        // Both notifications arrive on whichever thread changed the state.
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.thermalState = ProcessInfo.processInfo.thermalState
            }
            .store(in: &cancellables)
    }
    
    func reportSlowFrames() {
        guard !hasSlowFrames else { return }
        MXLog.info("Live wallpapers stay still for this session: frames are too slow.")
        hasSlowFrames = true
    }
    
    func reportSlowThumbnails() {
        switch thumbnailQuality {
        case .full:
            MXLog.info("Live wallpaper thumbnails draw at half resolution for this session: frames are too slow.")
            thumbnailQuality = .half
        case .half:
            MXLog.info("Live wallpaper thumbnails stay still for this session: frames are too slow.")
            thumbnailQuality = .still
        case .still:
            break
        }
    }
    
    func reportUnavailable(_ artwork: ChatArtwork) {
        unavailableArtworks.insert(artwork)
    }
    
    func policy(for artwork: ChatArtwork, isOnScreen: Bool, isCovered: Bool = false, reducesMotion: Bool) -> WallpaperMotionPolicy {
        WallpaperMotionPolicy(isOnScreen: isOnScreen,
                              isCovered: isCovered,
                              reducesMotion: reducesMotion,
                              isLowPowerModeEnabled: isLowPowerModeEnabled,
                              thermalState: thermalState,
                              hasSlowFrames: hasSlowFrames,
                              isRendererAvailable: !unavailableArtworks.contains(artwork))
    }
    
    /// One policy for a whole screen of tiles, so it leaves out what concerns a single artwork.
    func thumbnailPolicy(isCovered: Bool, reducesMotion: Bool) -> WallpaperMotionPolicy {
        WallpaperMotionPolicy(isCovered: isCovered,
                              reducesMotion: reducesMotion,
                              isLowPowerModeEnabled: isLowPowerModeEnabled,
                              thermalState: thermalState,
                              hasSlowFrames: hasSlowFrames || thumbnailQuality == .still)
    }
}
