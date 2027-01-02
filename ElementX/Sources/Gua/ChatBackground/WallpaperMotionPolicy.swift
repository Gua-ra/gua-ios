//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct WallpaperMotionPolicy: Equatable {
    enum Motion {
        case animating
        case paused
        case still
    }
    
    var isOnScreen = true
    var isAppActive = true
    /// Also true when the composer extends to the navigation bar and no part of the chat is visible.
    var isCovered = false
    var reducesMotion = false
    var isLowPowerModeEnabled = false
    var thermalState = ProcessInfo.ThermalState.nominal
    var hasSlowFrames = false
    var isRendererAvailable = true
    
    var motion: Motion {
        if !isRendererAvailable || reducesMotion || isLowPowerModeEnabled || Self.isTooHot(thermalState) || hasSlowFrames {
            return .still
        }
        if !isOnScreen || !isAppActive || isCovered {
            return .paused
        }
        return .animating
    }
    
    /// Tilt does not require the shader renderer.
    var tiltMotion: Motion {
        var policy = self
        policy.isRendererAvailable = true
        return policy.motion
    }
    
    func including(isInWindow: Bool, isSceneActive: Bool, isCovered: Bool) -> WallpaperMotionPolicy {
        var policy = self
        policy.isOnScreen = isOnScreen && isInWindow
        policy.isAppActive = isAppActive && isSceneActive
        policy.isCovered = self.isCovered || isCovered
        return policy
    }
    
    static func isTooHot(_ thermalState: ProcessInfo.ThermalState) -> Bool {
        thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }
}

/// Evaluates GPU time instead of frame intervals, which also include main thread stalls.
nonisolated struct WallpaperFrameWatchdog {
    static let framesPerSecond = 30
    static let tolerance: TimeInterval = 0.004
    static let limit = 1.5 / Double(framesPerSecond) + tolerance
    /// GPU time budget per frame for all visible tiles. Reserves capacity for scrolling.
    static let thumbnailLimit: TimeInterval = 0.008
    static let window: TimeInterval = 2
    static let minimumFrames = 10
    
    private let limit: TimeInterval
    private var frames: [(end: TimeInterval, duration: TimeInterval)] = []
    private(set) var hasTripped = false
    
    init(limit: TimeInterval = WallpaperFrameWatchdog.limit) {
        self.limit = limit
    }
    
    mutating func recordFrame(duration: TimeInterval, endingAt end: TimeInterval) -> Bool {
        guard !hasTripped else { return true }
        
        frames.append((end, duration))
        frames.removeAll { $0.end <= end - Self.window }
        guard frames.count >= Self.minimumFrames else { return false }
        
        let durations = frames.map(\.duration).sorted()
        let percentile90 = durations[Int((Double(durations.count) * 0.9).rounded(.up)) - 1]
        hasTripped = percentile90 > limit
        return hasTripped
    }
    
    mutating func restart() {
        frames.removeAll()
    }
}
