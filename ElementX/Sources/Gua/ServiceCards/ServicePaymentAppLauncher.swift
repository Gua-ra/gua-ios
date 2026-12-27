//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import UIKit

// sourcery: AutoMockable
protocol ServiceURLOpenerProtocol {
    /// - Returns: Whether something opened. With `universalLinksOnly`, a link that no installed app claims opens nothing.
    func open(_ url: URL, universalLinksOnly: Bool) async -> Bool
}

struct ServiceURLOpener: ServiceURLOpenerProtocol {
    func open(_ url: URL, universalLinksOnly: Bool) async -> Bool {
        await UIApplication.shared.open(url, options: universalLinksOnly ? [.universalLinksOnly: true] : [:])
    }
}

/// Opens the apps a payment sheet lists. The addresses are used exactly as listed, so none of them carries the code,
/// the amount or a name.
struct ServicePaymentAppLauncher {
    enum Outcome {
        case openedApp
        /// The store page of an app without links, where the person opens the app.
        case openedStore
        case failed
    }
    
    let opener: ServiceURLOpenerProtocol
    
    func open(_ target: ServicePaymentTarget) async -> Outcome {
        guard !target.links.isEmpty else {
            return await openStore(of: target) ? .openedStore : .failed
        }
        for link in target.links {
            guard await !opener.open(link, universalLinksOnly: true) else {
                return .openedApp
            }
        }
        return .failed
    }
    
    /// After a failed launch, only call this for the person's own tap on the store button.
    func openStore(of target: ServicePaymentTarget) async -> Bool {
        guard let storeURL = target.storeURL else {
            return false
        }
        return await opener.open(storeURL, universalLinksOnly: false)
    }
}
