//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

enum ServicePaymentScreenViewModelAction: Equatable {
    enum PortalPage {
        /// Where the card's pay button leads.
        case payment
        /// Where the card's other button leads.
        case details
    }
    
    case openPortal(PortalPage)
    case sendReceipt(ComposerAttachmentType)
    case dismiss
}

enum ServicePaymentScreenViewAction {
    case select(ServicePayment.Option)
    /// Continues with the card that has to be paid first.
    case payFirstCard
    case confirmAmount
    case copyCode
    case toggleCode
    case openApp(ServicePaymentApp)
    case chooseTarget(ServicePaymentTarget, ServicePaymentApp)
    /// Changes an earlier choice between two apps of the same name.
    case switchTarget(ServicePaymentApp)
    case openStoreAfterFailure
    case payWithOtherDevice
    case notPaid
    case requestNewCode
    case sendReceipt(ComposerAttachmentType)
    case openPortal
    case retry
    case back
    case close
}

struct ServicePaymentScreenViewState: BindableState {
    enum Step {
        case loading, unavailable, choose, amount, pay, qrCode, returned, expired
        /// Nothing to pay now, because it is paid or being checked.
        case settled
    }
    
    enum CopyState {
        case notCopied, copied, failed
    }
    
    /// Why the code pays another amount than the last one the person copied.
    enum AmountNotice: Hashable {
        case selectedOther
        case changed(earlierMinor: Int64)
    }
    
    /// What the code pays. It stays on screen after the code itself is gone.
    struct Details: Hashable {
        let minor: Int64
        let payee: ServicePaymentCode.Payee
        let reference: String
        let balance: ServicePaymentCode.Balance?
        let note: String?
    }
    
    /// What is open before and after the payment, in the box with the amount.
    struct BalanceRows: Hashable {
        /// Nil while the code is requested.
        let balance: ServicePaymentCode.Balance?
        /// The most a typed amount can be. The values take its width, so the rows wrap the same way before and after the answer.
        let widestMinor: Int64?
    }
    
    struct FailedLaunch: Hashable {
        let app: ServicePaymentApp
        let target: ServicePaymentTarget
    }
    
    /// The title of the card, shown until the service's own texts arrive. Nil once the sheet is about another one.
    var cardTitle: String?
    let canSendReceipt: Bool
    /// The language of the card's approval, or nil for the app language.
    var locale: ServiceLocale?
    
    var step: Step = .loading
    /// Nil until the texts arrive. Every step but `loading` and `unavailable` has them.
    var sheet: ServicePaymentSheet?
    var payment: ServicePayment?
    var readAt: Date?
    /// What changed while the person was choosing.
    var changeMessage: String?
    
    var selectedOption: ServicePayment.Option?
    
    var details: Details?
    /// Nil while it is requested, and gone as soon as it may no longer be used.
    var code: ServiceSecret?
    var copyState: CopyState = .notCopied
    var isCodeShown = false
    /// Stays true after the code was hidden again.
    var isCodeRevealed = false
    var amountNotice: AmountNotice?
    var isCopyFirstShown = false
    var failedLaunch: FailedLaunch?
    
    var lastUsedAppID: String?
    var chosenTargetIDs: [String: String] = [:]
    
    var bindings = ServicePaymentScreenViewStateBindings()
    
    var canGoBack: Bool {
        switch step {
        case .amount, .pay, .qrCode: true
        case .loading, .unavailable, .choose, .returned, .expired, .settled: false
        }
    }
    
    var typedRange: ClosedRange<Int64>? {
        guard case .typed(let range) = selectedOption?.amount else { return nil }
        return range
    }
    
    var typedMinor: Int64? {
        sheet?.minor(from: bindings.amount)
    }
    
    /// The amount a code is requested for.
    var selectedMinor: Int64? {
        switch selectedOption?.amount {
        case .fixed(let minor): minor
        case .typed(let range): typedMinor.flatMap { range.contains($0) ? $0 : nil }
        case nil: nil
        }
    }
    
    var isTypedAmountTooHigh: Bool {
        guard let typedMinor, let typedRange else { return false }
        return typedMinor > typedRange.upperBound
    }
    
    /// Nil when the box with the amount says nothing about a balance.
    var balanceRows: BalanceRows? {
        switch step {
        case .pay, .qrCode:
            let widestMinor = typedRange?.upperBound
            if let details {
                return details.balance.map { BalanceRows(balance: $0, widestMinor: widestMinor) }
            }
            // A typed amount below the maximum leaves a balance, so its rows wait for the answer and nothing moves when it comes.
            guard let widestMinor, let selectedMinor, selectedMinor < widestMinor else { return nil }
            return BalanceRows(balance: nil, widestMinor: widestMinor)
        case .returned, .expired:
            // Once the person may have paid, neither balance is certain.
            return nil
        case .loading, .unavailable, .choose, .amount, .settled:
            return nil
        }
    }
    
    var amountNoticeText: String? {
        guard let sheet else { return nil }
        return switch amountNotice {
        case .selectedOther: sheet.texts.selectedOther
        case .changed(let earlierMinor): sheet.texts.text(.changed, .amount, sheet.formatted(minor: earlierMinor))
        case nil: nil
        }
    }
    
    /// After a failed copy the person can only take the code by hand, so the code must have been on screen.
    var hasCodeToPaste: Bool {
        copyState == .copied || (copyState == .failed && isCodeRevealed)
    }
    
    /// The person took the code that is on screen now.
    var canHavePaid: Bool {
        switch step {
        case .pay: copyState == .copied || isCodeRevealed
        case .qrCode: true
        case .loading, .unavailable, .choose, .amount, .returned, .expired, .settled: false
        }
    }
    
    func chosenTarget(of app: ServicePaymentApp) -> ServicePaymentTarget? {
        guard app.choice != nil else { return app.targets.first }
        return app.targets.first { $0.id == chosenTargetIDs[app.id] }
    }
}

struct ServicePaymentScreenViewStateBindings {
    var amount = ""
    /// The app whose name stands for two, while the person is asked which one they use.
    var appToChoose: ServicePaymentApp?
}

extension ServicePaymentScreenViewState.Details {
    init(_ code: ServicePaymentCode) {
        self.init(minor: code.minor, payee: code.payee, reference: code.reference, balance: code.balance, note: code.note)
    }
}
