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

struct ServicePaymentPasteboard: ServicePaymentPasteboardProtocol {
    /// Put on the item itself, so that a code copied before the app was closed is still recognised.
    private static let codeType = "global.gua.payment-code"
    
    private let pasteboard: UIPasteboard
    
    init(pasteboard: UIPasteboard = .general) {
        self.pasteboard = pasteboard
    }
    
    func copy(_ code: ServiceSecret, expirationDate: Date) -> Bool {
        let previousChangeCount = pasteboard.changeCount
        pasteboard.setItems([[UTType.utf8PlainText.identifier: code.value, Self.codeType: Data([1])]],
                            options: [.localOnly: true, .expirationDate: expirationDate])
        
        // The system reports no failure, so this is the only way to notice one.
        return pasteboard.changeCount != previousChangeCount && pasteboard.hasStrings
    }
    
    func clear() {
        guard pasteboard.contains(pasteboardTypes: [Self.codeType]) else { return }
        pasteboard.items = []
    }
}
