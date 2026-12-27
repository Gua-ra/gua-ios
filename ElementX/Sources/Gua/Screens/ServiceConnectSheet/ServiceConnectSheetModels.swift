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
    /// Shown as sent, so an address that only looks like another one stays recognisable.
    let host: String
    /// The sender's name in the room, when it can name the service in the title.
    var serviceName: String?
    /// Whether the card offers a payment, which the message then mentions.
    var canPay = false
    /// The language of the card's approval, or nil for the app language.
    var locale: ServiceLocale?
    var isConnecting = false
    var hasFailed = false
}
