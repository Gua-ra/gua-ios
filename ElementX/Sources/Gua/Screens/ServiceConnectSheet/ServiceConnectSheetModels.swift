//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

enum ServiceConnectSheetViewModelAction {
    case connected
    case openPortal
    case dismiss
}

enum ServiceConnectSheetViewAction {
    case signIn
    case openPortal
    case cancel
}

struct ServiceConnectSheetViewState: BindableState {
    enum Purpose {
        case seeValues, pay
    }
    
    let purpose: Purpose
    /// Displayed exactly as received. Decoding Punycode would conceal homograph domains.
    let host: String
    /// Display name of the sender in the room. Nil when it is missing, too long or rejected by the content rules.
    var serviceName: String?
    /// Whether the card has a payment button, regardless of `purpose`.
    var canPay = false
    /// Nil falls back to the app language.
    var locale: ServiceLocale?
    var isConnecting = false
    var hasFailed = false
}
