//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Testing
import UIKit

/// A new simulator has accessibility off, and SwiftUI then gives a window no accessibility elements.
func turnOnAccessibility() throws {
    let library = try #require(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
    let setAccessibilityEnabled = try #require(dlsym(library, "_AXSSetAccessibilityEnabled"))
    unsafeBitCast(setAccessibilityEnabled, to: (@convention(c) (Int32) -> Void).self)(1)
}

extension UIWindow {
    /// The window and every object in it that VoiceOver can reach, alerts included, each once.
    /// A hidden or transparent view, or one VoiceOver is told to skip, is left out with everything in it.
    var accessibilityObjects: [NSObject] {
        var objects: [NSObject] = []
        var queue: [NSObject] = [self]
        var visited = Set<ObjectIdentifier>()
        while !queue.isEmpty {
            let object = queue.removeFirst()
            guard visited.insert(ObjectIdentifier(object)).inserted, !object.accessibilityElementsHidden else { continue }
            if let view = object as? UIView, view.isHidden || view.alpha < 0.01 {
                continue
            }
            objects.append(object)
            queue += (object.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                queue += (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            }
            if let view = object as? UIView {
                queue += view.subviews
            }
        }
        return objects
    }
}
