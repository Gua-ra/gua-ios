//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

nonisolated enum LiveThumbnailQuality {
    case full
    case half
    case still
    
    var resolution: CGFloat {
        self == .full ? 1 : 0.5
    }
}

@Observable
final class LiveWallpaperConditions {
    static let shared = LiveWallpaperConditions()
    /// Rendering heats the device. The cool-down prevents live wallpapers from repeatedly starting and stopping.
    static let thermalCoolDown: Duration = .seconds(60)
    
    private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var thermalState: ProcessInfo.ThermalState
    private(set) var hasSlowFrames = false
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
        
        // Both notifications can be posted on a background thread.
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
        MXLog.info("Disabling live wallpaper animation until the app restarts because rendering is too slow.")
        hasSlowFrames = true
    }
    
    func reportSlowThumbnails() {
        switch thumbnailQuality {
        case .full:
            MXLog.info("Reducing live wallpaper thumbnails to half resolution until the app restarts because rendering is too slow.")
            thumbnailQuality = .half
        case .half:
            MXLog.info("Disabling live wallpaper thumbnail animation until the app restarts because rendering is too slow.")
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
    
    func thumbnailPolicy(isCovered: Bool, reducesMotion: Bool) -> WallpaperMotionPolicy {
        WallpaperMotionPolicy(isCovered: isCovered,
                              reducesMotion: reducesMotion,
                              isLowPowerModeEnabled: isLowPowerModeEnabled,
                              thermalState: thermalState,
                              hasSlowFrames: hasSlowFrames || thumbnailQuality == .still)
    }
}
