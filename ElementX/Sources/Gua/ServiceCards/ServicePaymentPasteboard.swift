//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UniformTypeIdentifiers

// sourcery: AutoMockable
protocol ServicePaymentPasteboardProtocol {
    /// Keeps the code on this device only, and no longer than `expirationDate`.
    /// - Returns: Whether the system accepted the copy.
    func copy(_ code: ServiceSecret, expirationDate: Date) -> Bool
    /// Removes the copied code, unless something else was copied since.
    func clear()
}

final class ServicePaymentPasteboard: ServicePaymentPasteboardProtocol {
    /// One for all sheets, so that the next one still recognises a code copied in an earlier one.
    static let shared = ServicePaymentPasteboard()
    
    private let pasteboard = UIPasteboard.general
    private var changeCount: Int?
    
    private init() { }
    
    func copy(_ code: ServiceSecret, expirationDate: Date) -> Bool {
        let previousChangeCount = pasteboard.changeCount
        pasteboard.setItems([[UTType.utf8PlainText.identifier: code.value]],
                            options: [.localOnly: true, .expirationDate: expirationDate])
        
        // The system reports no failure, so this is the only way to notice one.
        guard pasteboard.changeCount != previousChangeCount, pasteboard.hasStrings else {
            return false
        }
        changeCount = pasteboard.changeCount
        return true
    }
    
    func clear() {
        guard let changeCount, changeCount == pasteboard.changeCount else { return }
        pasteboard.items = []
        self.changeCount = nil
    }
}
