//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import QuartzCore

/// The shader's `u_time`: the still time plus the seconds spent animating.
nonisolated struct LiveWallpaperClock {
    /// Wraps the time so the Float keeps millisecond precision.
    static let period: TimeInterval = 1800
    /// How long the wallpaper takes to fade out before the time wraps, and to fade back in after it.
    static let restartFade: TimeInterval = 1
    
    let stillTime: TimeInterval
    private var elapsed: TimeInterval = 0
    private var runningSince: TimeInterval?
    
    init(stillTime: TimeInterval) {
        self.stillTime = stillTime
    }
    
    mutating func start(at time: TimeInterval) {
        guard runningSince == nil else { return }
        runningSince = time
    }
    
    mutating func pause(at time: TimeInterval) {
        guard let runningSince else { return }
        elapsed += max(0, time - runningSince)
        self.runningSince = nil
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
        stillTime + elapsed + (runningSince.map { max(0, time - $0) } ?? 0)
    }
}
