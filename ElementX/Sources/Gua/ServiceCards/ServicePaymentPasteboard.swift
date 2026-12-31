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
    /// The code must stay on this device and expire at `expirationDate`.
    func copy(_ code: ServiceSecret, expirationDate: Date) -> Bool
    /// Removes the code if it is still the content of the pasteboard.
    func clear()
}

struct ServicePaymentPasteboard: ServicePaymentPasteboardProtocol {
    /// Marks the pasteboard item as a payment code, to recognise it after an app restart.
    private static let codeType = "global.gua.payment-code"
    
    private let pasteboard: UIPasteboard
    
    init(pasteboard: UIPasteboard = .general) {
        self.pasteboard = pasteboard
    }
    
    func copy(_ code: ServiceSecret, expirationDate: Date) -> Bool {
        let previousChangeCount = pasteboard.changeCount
        pasteboard.setItems([[UTType.utf8PlainText.identifier: code.value, Self.codeType: Data([1])]],
                            options: [.localOnly: true, .expirationDate: expirationDate])
        
        // `setItems` does not report failures.
        return pasteboard.changeCount != previousChangeCount && pasteboard.hasStrings
    }
    
    func clear() {
        guard pasteboard.contains(pasteboardTypes: [Self.codeType]) else { return }
        pasteboard.items = []
    }
}
