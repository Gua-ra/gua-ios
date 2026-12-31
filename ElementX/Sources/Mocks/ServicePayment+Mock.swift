//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

extension ServicePaymentSheet {
    /// Parsed from JSON in the format of the service response, without logos.
    static let mock: ServicePaymentSheet = {
        let json = """
        {
            "v": 1, "locale": "pt-BR", "currency": "BRL",
            "texts": {
                "title": "Pay", "choose": "What do you want to pay?", "choose_loading": "Checking the amounts…",
                "updated": "Updated today at {time}.",
                "amount_title": "How much do you want to pay now?", "amount_title_short": "Amount",
                "amount_hint": "Enter an amount up to {max}.", "amount_too_high": "That is too much. Enter up to {max}.",
                "continue": "Continue", "pay_label": "Amount to pay", "payee_label": "Payee",
                "balance_label": "Current balance", "after_label": "Balance after the payment",
                "after_note": "This balance only applies after the payment is made and recorded.",
                "step_copy": "Copy the code", "copy": "Copy code", "copying": "Creating the code…", "copied": "Code copied",
                "copy_again": "Copy again", "copy_failed": "Couldn’t copy. Try again.",
                "show_code": "Show the code", "hide_code": "Hide the code", "hold_to_copy": "Touch and hold the code to copy it.",
                "changed": "The amount changed. Copy the new code. Don’t use the earlier one, for {amount}.",
                "selected_other": "You chose another amount. Copy the new code before you open the bank.",
                "copy_first": "Copy the code before you open the bank.",
                "step_open": "Open your bank’s app", "paste": "Choose to pay with a code and paste it.",
                "paste_after_manual_copy": "After you copy the code, open your bank and paste it.",
                "check": "Check the payee and the amount before you confirm.",
                "after": "After you pay, save the receipt at the bank and come back to send it.",
                "last_opened": "Opened last time", "store_ios": "View in the App Store", "store_android": "View in Google Play",
                "store_hint_ios": "Example Bank and Demo Bank: tap Open in the App Store.",
                "other_device": "Pay with another device", "other_device_detail": "Scan the QR code with the other phone",
                "scan": "Open the bank’s app on the other device and scan the QR code.",
                "return_title": "Did you pay?", "return_bar": "Receipt", "return_amount_label": "Amount of the code",
                "return_text": "Send the receipt you saved at the bank in this chat. The balance only changes after it is recorded.",
                "return_text_manual": "Send the receipt you saved at the bank in this chat. It will be checked by hand.",
                "send_receipt": "Send receipt", "not_paid": "I haven’t paid yet",
                "expired": "15 minutes have passed and the code is no longer shown. If you paid, send the receipt. If not, create a new code and don’t use the earlier one.",
                "new_code": "Create a new code",
                "unavailable_title": "Couldn’t get the current amount",
                "unavailable_text": "The service didn’t answer and no code was created. Try again in a few minutes.",
                "retry": "Try again", "open_portal": "View class", "back": "Back", "close": "Close", "cancel": "Cancel"
            },
            "apps": [
                { "id": "app1", "name": "Example Bank", "failed_ios": "Couldn’t open Example Bank. Look for the app on the Home Screen.",
                  "choose": { "title": "Which Example Bank app do you use?", "message_ios": "Its page opens in the App Store.", "switch": "Use the other Example Bank app" },
                  "targets": [ { "id": "app1a", "name": "Example Bank", "detail": "For people", "ios_links": [], "app_store": "123456789" },
                               { "id": "app1b", "name": "Example Bank Business", "detail": "For companies", "ios_links": [], "app_store": "123456780" } ] },
                { "id": "app2", "name": "Other Bank", "background": "#1F4E3D", "failed_ios": "Couldn’t open Other Bank. Look for the app on the Home Screen.",
                  "targets": [ { "id": "app2a", "name": "Other Bank", "ios_links": ["https://other.example.org/open/"], "app_store": "123456781" } ] },
                { "id": "app3", "name": "Sample Bank", "background": "#5B3A8C", "failed_ios": "Couldn’t open Sample Bank. Look for the app on the Home Screen.",
                  "targets": [ { "id": "app3a", "name": "Sample Bank", "ios_links": ["https://sample.example.org/open/"], "app_store": "123456782" } ] },
                { "id": "app4", "name": "Demo Bank", "failed_ios": "Couldn’t open Demo Bank. Look for the app on the Home Screen.",
                  "targets": [ { "id": "app4a", "name": "Demo Bank", "ios_links": [], "app_store": "123456783" } ] }
            ]
        }
        """
        do {
            return try ServicePaymentSheet(ServiceCardObject(data: Data(json.utf8)))
        } catch {
            fatalError("The mock breaks the format: \(error)")
        }
    }()
}

extension ServicePayment {
    static func mock(state: State = .open,
                     message: String? = nil,
                     detail: String? = nil,
                     notice: Notice? = nil,
                     warning: Warning? = nil,
                     options: [Option] = [.mockChildTickets, .mockAdultTickets, .mockAllTickets, .mockTyped],
                     payFirst: CardToPayFirst? = nil) -> ServicePayment {
        ServicePayment(state: state,
                       title: "Pottery class",
                       message: message,
                       detail: detail,
                       notice: notice,
                       warning: warning,
                       options: state == .open ? options : [],
                       payFirst: payFirst)
    }
}

extension ServicePayment.Option {
    static let mockChildTickets = ServicePayment.Option(id: "child", label: "Child tickets", detail: "Ages 6 to 12", note: nil, amount: .fixed(159_000))
    static let mockAdultTickets = ServicePayment.Option(id: "adults", label: "Adult tickets", detail: nil, note: "The receipt will be checked by hand.", amount: .fixed(276_000))
    static let mockAllTickets = ServicePayment.Option(id: "all", label: "All tickets", detail: "Adults and children", note: nil, amount: .fixed(435_000))
    static let mockTyped = ServicePayment.Option(id: "other", label: "Another amount", detail: "You choose how much to pay now", note: nil, amount: .typed(1...159_000))
}

extension ServicePaymentCode {
    static func mock(minor: Int64 = 159_000, open: Int64? = nil, showFor: TimeInterval = 900, note: String? = nil) -> ServicePaymentCode {
        ServicePaymentCode(code: ServiceSecret("EXAMPLE-0000-1111-2222-3333-4444-5555-6666-7777-8888-\(minor)"),
                           minor: minor,
                           payee: Payee(name: "Craft Studio", bank: "Example Bank"),
                           reference: "Pottery class",
                           balance: open.map { Balance(open: $0, after: $0 - minor) },
                           showFor: showFor,
                           note: note)
    }
}
