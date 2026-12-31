//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

enum ServicePaymentScreenViewModelAction: Equatable {
    enum PortalPage {
        case payment
        /// Falls back to `ServiceCardLinks.pay` when the card has no other button.
        case details
    }
    
    case openPortal(PortalPage)
    case sendReceipt(ComposerAttachmentType)
    case dismiss
}

enum ServicePaymentScreenViewAction {
    case select(ServicePayment.Option)
    case payFirstCard
    case confirmAmount
    case copyCode
    case toggleCode
    case openApp(ServicePaymentApp)
    case chooseTarget(ServicePaymentTarget, ServicePaymentApp)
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
        /// The payment is complete or under review.
        case settled
    }
    
    enum CopyState {
        case notCopied, copied, failed
    }
    
    enum AmountNotice: Hashable {
        case selectedOther
        case changed(earlierMinor: Int64)
    }
    
    /// Retained after the code expires.
    struct Details: Hashable {
        let minor: Int64
        let payee: ServicePaymentCode.Payee
        let reference: String
        let balance: ServicePaymentCode.Balance?
        let note: String?
    }
    
    struct BalanceRows: Hashable {
        /// Nil until the code response arrives.
        let balance: ServicePaymentCode.Balance?
        /// Upper limit of a custom amount. Nil for a fixed amount.
        let widestMinor: Int64?
    }
    
    struct FailedLaunch: Hashable {
        let app: ServicePaymentApp
        let target: ServicePaymentTarget
    }
    
    /// Shown until `payment` is loaded. Nil after the user continues with another card.
    var cardTitle: String?
    let canSendReceipt: Bool
    /// Nil falls back to the app language.
    var locale: ServiceLocale?
    
    var step: Step = .loading
    /// Can be nil only in the steps `loading` and `unavailable`.
    var sheet: ServicePaymentSheet?
    var payment: ServicePayment?
    var readAt: Date?
    var changeMessage: String?
    
    var selectedOption: ServicePayment.Option?
    
    var details: Details?
    /// Nil until the response arrives and after the code expires.
    var code: ServiceSecret?
    var copyState: CopyState = .notCopied
    var isCodeShown = false
    /// True once the code has been shown as text, even if it is hidden again.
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
    
    var balanceRows: BalanceRows? {
        switch step {
        case .pay, .qrCode:
            let widestMinor = typedRange?.upperBound
            if let details {
                return details.balance.map { BalanceRows(balance: $0, widestMinor: widestMinor) }
            }
            // A custom amount below the maximum leaves an outstanding balance. Show placeholder rows until the response arrives.
            guard let widestMinor, let selectedMinor, selectedMinor < widestMinor else { return nil }
            return BalanceRows(balance: nil, widestMinor: widestMinor)
        case .returned, .expired:
            // Both balances are unknown once the user may have paid.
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
    
    /// After a failed copy, the user can only copy the code manually, which requires showing it first.
    var hasCodeToPaste: Bool {
        copyState == .copied || (copyState == .failed && isCodeRevealed)
    }
    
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
    var appToChoose: ServicePaymentApp?
}

extension ServicePaymentScreenViewState.Details {
    init(_ code: ServicePaymentCode) {
        self.init(minor: code.minor, payee: code.payee, reference: code.reference, balance: code.balance, note: code.note)
    }
}
