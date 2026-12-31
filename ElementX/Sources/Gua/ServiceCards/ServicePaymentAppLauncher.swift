//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import UIKit

// sourcery: AutoMockable
protocol ServiceURLOpenerProtocol {
    /// With `universalLinksOnly`, returns false when no installed app handles the link.
    func open(_ url: URL, universalLinksOnly: Bool) async -> Bool
}

struct ServiceURLOpener: ServiceURLOpenerProtocol {
    func open(_ url: URL, universalLinksOnly: Bool) async -> Bool {
        await UIApplication.shared.open(url, options: universalLinksOnly ? [.universalLinksOnly: true] : [:])
    }
}

/// Do not add the code, the amount or a name to the URLs.
struct ServicePaymentAppLauncher {
    enum Outcome {
        case openedApp
        /// App Store page of an app without universal links. The user opens the app from there.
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
    
    /// After a failed launch, call this only when the user taps the store button.
    func openStore(of target: ServicePaymentTarget) async -> Bool {
        guard let storeURL = target.storeURL else {
            return false
        }
        return await opener.open(storeURL, universalLinksOnly: false)
    }
}
