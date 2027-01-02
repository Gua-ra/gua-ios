//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import QuartzCore

nonisolated struct LiveWallpaperClock {
    /// Shader time wraps after this period to keep millisecond precision in a Float.
    static let period: TimeInterval = 1800
    static let restartFade: TimeInterval = 1
    
    let stillTime: TimeInterval
    /// Caps the time step at three frames to prevent a visible jump after a main thread stall.
    let maximumStep: TimeInterval
    private var elapsed: TimeInterval = 0
    private var runningSince: TimeInterval?
    private var lastFrame: TimeInterval = 0
    
    init(stillTime: TimeInterval, framesPerSecond: Int = WallpaperFrameWatchdog.framesPerSecond) {
        self.stillTime = stillTime
        maximumStep = 3 / Double(framesPerSecond)
    }
    
    mutating func advance(to time: TimeInterval) {
        guard let runningSince else {
            runningSince = time
            lastFrame = time
            return
        }
        self.runningSince = runningSince + max(0, time - lastFrame - maximumStep)
        lastFrame = max(lastFrame, time)
    }
    
    mutating func pause(at time: TimeInterval) {
        elapsed += runningTime(at: time)
        runningSince = nil
    }
    
    func time(at time: TimeInterval) -> Float {
        Float(total(at: time).truncatingRemainder(dividingBy: Self.period))
    }
    
    /// Reaches zero at the wrap, where the animation of most artworks is discontinuous.
    func restartOpacity(at time: TimeInterval) -> Double {
        let total = total(at: time)
        let sinceWrap = total.truncatingRemainder(dividingBy: Self.period)
        let distance = total < Self.period ? Self.period - total : min(sinceWrap, Self.period - sinceWrap)
        return min(1, distance / Self.restartFade)
    }
    
    private func total(at time: TimeInterval) -> TimeInterval {
        stillTime + elapsed + runningTime(at: time)
    }
    
    private func runningTime(at time: TimeInterval) -> TimeInterval {
        guard let runningSince else { return 0 }
        return max(0, min(time, lastFrame + maximumStep) - runningSince)
    }
}
