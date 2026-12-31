//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import CoreMotion
import SwiftUI

/// Parallax tilt of an artwork view in interface coordinates. Zero at rest.
@Observable
final class WallpaperParallax {
    /// Filters sensor noise that would otherwise invalidate the view at the gyroscope's update rate.
    static let minimumChange = 0.001
    
    var tilt = SIMD2<Double>.zero
    /// Tilt used by the live renderer. Excluded from observation to avoid invalidating the still image.
    @ObservationIgnored private(set) var appliedTilt = SIMD2<Double>.zero
    
    @discardableResult
    func apply(_ newTilt: SIMD2<Double>, movesStill: Bool = true) -> Bool {
        let change = newTilt - appliedTilt
        guard (change * change).sum().squareRoot() >= Self.minimumChange else { return false }
        appliedTilt = newTilt
        if movesStill {
            moveStillToAppliedTilt()
        }
        return true
    }
    
    func moveStillToAppliedTilt() {
        if tilt != appliedTilt {
            tilt = appliedTilt
        }
    }
    
    func forgetAppliedTilt() {
        appliedTilt = .zero
    }
}

/// Shared, because an app should create only one CMMotionManager.
final class WallpaperTiltSensor {
    static let shared = WallpaperTiltSensor()
    static let updateInterval: TimeInterval = 1.0 / 60
    
    private let manager = CMMotionManager()
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    
    var isSupported: Bool {
        ChatLiveWallpaperView.isEnabled && manager.isDeviceMotionAvailable
    }
    
    /// Delivers bias-corrected rotation rates in rad/s on the main queue.
    func subscribe(_ subscriber: AnyObject, onSample: @escaping (_ rate: SIMD3<Double>, _ time: TimeInterval) -> Void) {
        guard isSupported else { return }
        subscribers[ObjectIdentifier(subscriber)] = Subscriber(object: subscriber, onSample: onSample)
        guard !manager.isDeviceMotionActive else { return }
        
        manager.deviceMotionUpdateInterval = Self.updateInterval
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            subscribers = subscribers.filter { $0.value.object != nil }
            guard !subscribers.isEmpty else {
                manager.stopDeviceMotionUpdates()
                return
            }
            
            let rate = SIMD3(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z)
            for subscriber in subscribers.values {
                subscriber.onSample(rate, motion.timestamp)
            }
        }
    }
    
    func unsubscribe(_ subscriber: AnyObject) {
        subscribers[ObjectIdentifier(subscriber)] = nil
        if subscribers.isEmpty, manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
    }
    
    private struct Subscriber {
        weak var object: AnyObject?
        let onSample: (_ rate: SIMD3<Double>, _ time: TimeInterval) -> Void
    }
}
