//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// What a person may pay for one card, as the service answers it now. Every amount is in minor units.
nonisolated struct ServicePayment: Hashable, Sendable {
    enum State: String, Sendable {
        case open, paid, review
    }
    
    struct Notice: Hashable, Sendable {
        let icon: ServiceCardIcon?
        let text: String
    }
    
    /// Something to do before paying, such as sending a receipt.
    struct Warning: Hashable, Sendable {
        let text: String
        let action: String
    }
    
    struct Option: Hashable, Identifiable, Sendable {
        enum Amount: Hashable, Sendable {
            case fixed(Int64)
            /// The person types an amount within these limits.
            case typed(ClosedRange<Int64>)
        }
        
        let id: String
        let label: String
        let detail: String?
        let note: String?
        let amount: Amount
    }
    
    /// The card that has to be paid first.
    struct CardToPayFirst: Hashable, Sendable {
        let ref: String
        let text: String
        let action: String
    }
    
    let state: State
    let title: String
    let message: String?
    let detail: String?
    let notice: Notice?
    let warning: Warning?
    /// In the order to show them. Empty unless the state is `open`.
    let options: [Option]
    let payFirst: CardToPayFirst?
}

/// A payment code and the texts beside it, all from one answer, so they always belong together. Never saved.
nonisolated struct ServicePaymentCode: Hashable, Sendable {
    struct Payee: Hashable, Sendable {
        let name: String
        let bank: String
    }
    
    /// What is open before and after this payment.
    struct Balance: Hashable, Sendable {
        let open: Int64
        let after: Int64
    }
    
    let code: ServiceSecret
    let minor: Int64
    let payee: Payee
    let reference: String
    /// Nil unless this payment leaves a part open.
    let balance: Balance?
    /// How long the code may stay on screen and in the pasteboard.
    let showFor: TimeInterval
    let note: String?
}

nonisolated enum ServicePaymentCodeAnswer: Hashable, Sendable {
    case code(ServicePaymentCode)
    /// The amount or the option no longer matches. The payment holds the current options.
    case changed(message: String, payment: ServicePayment)
}

nonisolated extension ServicePayment {
    init(_ object: ServiceCardObject) throws {
        state = try object.required(object.string("state").flatMap(State.init), "state")
        title = try object.text("title")
        message = try object.optionalText("message")
        detail = try object.optionalText("detail")
        notice = try object.object("notice").map { try Notice(icon: $0.icon("icon"), text: $0.text("text")) }
        warning = try object.object("warning").map { try Warning(text: $0.text("text"), action: $0.text("action")) }
        options = state == .open ? try object.objects("options").map(Option.init) : []
        payFirst = try object.object("oldest_open").map(CardToPayFirst.init)
        
        // An open payment without options has nothing to offer, and repeated ids could pay another option than the one tapped.
        guard state != .open || !options.isEmpty, Set(options.map(\.id)).count == options.count else {
            throw ServiceCardFormatError(field: "options")
        }
    }
}

private nonisolated extension ServicePayment.Option {
    init(_ object: ServiceCardObject) throws {
        id = try object.text("id")
        label = try object.text("label")
        detail = try object.optionalText("detail")
        note = try object.optionalText("note")
        
        switch try (object.minor("minor"), object.minor("min"), object.minor("max")) {
        case (let minor?, nil, nil):
            amount = .fixed(minor)
        case (nil, let min?, let max?) where min <= max:
            amount = .typed(min...max)
        default:
            throw ServiceCardFormatError(field: "minor")
        }
    }
}

private nonisolated extension ServicePayment.CardToPayFirst {
    init(_ object: ServiceCardObject) throws {
        ref = try object.required(object.string("ref").flatMap { ServiceCardParser.isRef($0) ? $0 : nil }, "ref")
        text = try object.text("text")
        action = try object.text("action")
    }
}

nonisolated extension ServicePaymentCode {
    private static let maxCodeLength = 1024
    private static let maxShowFor: Int64 = 3600
    
    init(_ object: ServiceCardObject) throws {
        // The one text the content rules do not cover, because it holds what they refuse.
        let code = try object.required(object.string("code"), "code")
        guard (1...Self.maxCodeLength).contains(code.utf8.count), !code.unicodeScalars.contains(where: \.isGuaControl) else {
            throw ServiceCardFormatError(field: "code")
        }
        let showFor = try object.required(object.integer("show_for"), "show_for")
        guard showFor > 0 else {
            throw ServiceCardFormatError(field: "show_for")
        }
        
        self.code = ServiceSecret(code)
        let minor = try object.required(object.minor("minor"), "minor")
        self.minor = minor
        payee = try object.required(object.object("payee").map { try Payee(name: $0.text("name"), bank: $0.text("bank")) }, "payee")
        reference = try object.text("reference")
        balance = try Balance(object, minor: minor)
        self.showFor = TimeInterval(min(showFor, Self.maxShowFor))
        note = try object.optionalText("note")
    }
}

private nonisolated extension ServicePaymentCode.Balance {
    /// Nil when the answer has neither amount. Amounts that do not add up could tell the person a wrong balance.
    init?(_ object: ServiceCardObject, minor: Int64) throws {
        switch try (object.minor("open"), object.minor("after")) {
        case (nil, nil):
            return nil
        case (let open?, let after?) where after == open - minor:
            self.init(open: open, after: after)
        default:
            throw ServiceCardFormatError(field: "after")
        }
    }
}

nonisolated extension ServicePaymentCodeAnswer {
    init(changed object: ServiceCardObject) throws {
        guard try object.string("error") == "changed" else {
            throw ServiceCardFormatError(field: "error")
        }
        self = try .changed(message: object.text("message"),
                            payment: ServicePayment(object.required(object.object("payment"), "payment")))
    }
}

private nonisolated extension ServiceCardObject {
    /// An amount in minor units. Nothing payable is zero or less, and other clients read numbers as doubles.
    func minor(_ key: String) throws -> Int64? {
        try integer(key).map { minor in
            guard (1..<(1 << 53)).contains(minor) else {
                throw ServiceCardFormatError(field: key)
            }
            return minor
        }
    }
}
