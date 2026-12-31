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
    
    /// Reaches zero at the wrap, where the animation of most artworks is discontinuous.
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

nonisolated enum LiveWallpaperPulse {
    static let rise: TimeInterval = 0.25
    static let decay: TimeInterval = 0.9
    static let duration: TimeInterval = 4.2
    
    static func value(secondsSinceSend seconds: TimeInterval) -> Double {
        guard seconds >= 0, seconds <= duration else { return 0 }
        let rising = min(1, seconds / rise)
        return rising * rising * (3 - 2 * rising) * exp(-max(0, seconds - rise) / decay)
    }
    
    /// A send during an active pulse restarts the rise from the current value.
    static func start(ofSendAt time: TimeInterval, currentStart: TimeInterval?) -> TimeInterval {
        let current = currentStart.map { value(secondsSinceSend: time - $0) } ?? 0
        // Inverse smoothstep of the rising edge.
        return time - rise * (0.5 - sin(asin(1 - 2 * current) / 3))
    }
}

final class ChatWallpaperSendPulse {
    private static var rooms: [String: ChatWallpaperSendPulse] = [:]
    
    private let now: () -> TimeInterval
    /// Backdated when a message is sent during an active pulse, to keep the value continuous.
    private(set) var pulseStart: TimeInterval?
    /// Top edge of the composer or of the preview controls, in global coordinates.
    var composerTop: CGFloat?
    private var seenTransactionIDs: Set<String> = []
    /// While true, local echoes do not trigger a pulse because they predate the opening of the timeline.
    private var isOpeningTimeline = true
    
    /// `now` must use the same time base as the renderer.
    init(now: @escaping () -> TimeInterval = CACurrentMediaTime) {
        self.now = now
    }
    
    static func forRoom(_ roomID: String) -> ChatWallpaperSendPulse {
        if let pulse = rooms[roomID] {
            return pulse
        }
        let pulse = ChatWallpaperSendPulse()
        rooms[roomID] = pulse
        return pulse
    }
    
    /// Only the room timeline shows the wallpaper.
    static func recordLocalEchoes(in items: [RoomTimelineItemProtocol], isSwitchingTimelines: Bool, roomID: String, timelineKind: TimelineKind) {
        switch timelineKind {
        case .live, .detached:
            forRoom(roomID).recordLocalEchoes(in: items, isSwitchingTimelines: isSwitchingTimelines)
        case .pinned, .thread, .media:
            break
        }
    }
    
    /// Messages sent from other devices have no local echo and do not trigger a pulse.
    func recordLocalEchoes(in items: [RoomTimelineItemProtocol], isSwitchingTimelines: Bool) {
        if isSwitchingTimelines {
            isOpeningTimeline = true
            pulseStart = nil
        }
        
        var hasNewLocalEcho = false
        for case let item as EventBasedTimelineItemProtocol in items where item.isOutgoing {
            if let transactionID = item.id.transactionID, seenTransactionIDs.insert(transactionID).inserted {
                hasNewLocalEcho = true
            }
        }
        
        if isOpeningTimeline {
            // The timeline can be empty initially. Opening completes with the first update that contains events.
            isOpeningTimeline = !items.contains { $0 is EventBasedTimelineItemProtocol || $0 is CollapsibleTimelineItem }
        } else if hasNewLocalEcho {
            recordSend()
        }
    }
    
    func recordSend() {
        pulseStart = LiveWallpaperPulse.start(ofSendAt: now(), currentStart: pulseStart)
    }
    
    func value(at time: TimeInterval) -> Double {
        guard let pulseStart else { return 0 }
        return LiveWallpaperPulse.value(secondsSinceSend: time - pulseStart)
    }
}
