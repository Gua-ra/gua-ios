//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import QuartzCore

/// The shader's `u_time`: the still time plus the seconds spent animating, which only drawn frames move on.
nonisolated struct LiveWallpaperClock {
    /// Wraps the time so the Float keeps millisecond precision.
    static let period: TimeInterval = 1800
    /// How long the wallpaper takes to fade out before the time wraps, and to fade back in after it.
    static let restartFade: TimeInterval = 1
    
    let stillTime: TimeInterval
    /// The most the time moves between two frames: three of the caller's frames, so a dropped frame keeps the speed
    /// while a stalled main thread pauses the motion instead of making it jump.
    let maximumStep: TimeInterval
    private var elapsed: TimeInterval = 0
    private var runningSince: TimeInterval?
    /// The latest frame while running; the time never reads more than `maximumStep` past it.
    private var lastFrame: TimeInterval = 0
    
    init(stillTime: TimeInterval, framesPerSecond: Int = WallpaperFrameWatchdog.framesPerSecond) {
        self.stillTime = stillTime
        maximumStep = 3 / Double(framesPerSecond)
    }
    
    /// Starts a paused clock, so it is only for a frame that is drawn.
    mutating func advance(to time: TimeInterval) {
        guard let runningSince else {
            runningSince = time
            lastFrame = time
            return
        }
        // Leaves out what a stall adds beyond one step.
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
    
    /// Zero where the time wraps, which would be a jump in most artworks.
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
