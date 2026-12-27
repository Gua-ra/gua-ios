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
    /// How long the device must stay below serious heat before live wallpapers move again. They add to the heat, so
    /// moving again as soon as the device cools would soon stop them again.
    static let thermalCoolDown: Duration = .seconds(60)
    
    private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Leaves serious heat or worse only once the device has stayed cooler for the whole cool-down.
    private(set) var thermalState: ProcessInfo.ThermalState
    /// Latched by any frame watchdog: every live wallpaper then stays still until the app restarts.
    private(set) var hasSlowFrames = false
    /// Steps down the same way, for the gallery's and the picker's tiles alone.
    private(set) var thumbnailQuality = LiveThumbnailQuality.full
    private(set) var unavailableArtworks: Set<ChatArtwork> = []
    
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var latestThermalState: ProcessInfo.ThermalState
    @ObservationIgnored private var coolDown: Task<Void, Never>?
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    
    init(thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState, clock: any Clock<Duration> = ContinuousClock()) {
        self.thermalState = thermalState
        latestThermalState = thermalState
        self.clock = clock
        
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
                self?.updateThermalState(ProcessInfo.processInfo.thermalState)
            }
            .store(in: &cancellables)
    }
    
    func updateThermalState(_ state: ProcessInfo.ThermalState) {
        latestThermalState = state
        if !WallpaperMotionPolicy.isTooHot(thermalState) || WallpaperMotionPolicy.isTooHot(state) {
            coolDown?.cancel()
            coolDown = nil
            thermalState = state
        } else if coolDown == nil {
            coolDown = Task { [weak self, clock] in
                try? await clock.sleep(for: Self.thermalCoolDown)
                guard !Task.isCancelled, let self else { return }
                coolDown = nil
                thermalState = latestThermalState
            }
        }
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
