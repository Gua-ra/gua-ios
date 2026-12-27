//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation

/// Answers of the service's payment addresses.
nonisolated enum ServicePaymentFixtures {
    static let card: JSONValue = .object(["v": .int(1), "as_of": .int(1_800_000_000_000), "refresh_after": .int(300), "pay": .string("sheet"),
                                          "title": .string("Pottery class"), "caption": .string("Starts 15 March"),
                                          "status": .object(["tone": .string("progress"), "text": .string("Deposit paid")]),
                                          "value": .object(["label": .string("Left"), "prefix": .string("R$"), "text": .string("1.210,00")]),
                                          "progress": .int(56), "progress_text": .string("56% paid"), "rows": .array([]), "note": .null])
    
    static let payment: JSONValue = .object(["state": .string("open"), "title": .string("Pay for Pottery class"), "message": .null, "detail": .string("Starts 15 March"),
                                             "notice": .object(["icon": .string("info"), "text": .string("A receipt is being checked")]),
                                             "warning": .object(["text": .string("You may have paid already"), "action": .string("Send a receipt")]),
                                             "options": .array([option, typedOption]),
                                             "oldest_open": .object(["ref": .string("drawing"), "text": .string("Drawing class fills up first"), "action": .string("Pay for Drawing class")])])
    
    static let option: JSONValue = .object(["id": .string("all"), "label": .string("All that is left"), "detail": .string("Adult tickets"), "minor": .int(121_000)])
    static let typedOption: JSONValue = .object(["id": .string("other"), "label": .string("Another amount"), "min": .int(100), "max": .int(121_000)])
    
    static let code: JSONValue = .object(["code": .string("PAY 0000 1111 2222 3333"), "minor": .int(121_000),
                                          "payee": .object(["name": .string("Craft Studio"), "bank": .string("Example Bank")]),
                                          "reference": .string("Pottery class"), "open": .int(200_000), "after": .int(79000), "show_for": .int(120), "note": .string("Adult tickets")])
    
    static let changed: JSONValue = .object(["error": .string("changed"), "message": .string("The amount changed"), "payment": payment])
    
    static let sheet: JSONValue = .object(["v": .int(1), "locale": .string("pt-BR"), "currency": .string("BRL"),
                                           "texts": .object(Dictionary(uniqueKeysWithValues: ServicePaymentTexts.Key.allCases.map { ($0.rawValue, .string("\($0.rawValue) {max}{time}{amount}")) })),
                                           "apps": .array([app, appWithTwoTargets])])
    
    static let target: JSONValue = .object(["id": .string("app1a"), "name": .string("Example Bank"), "detail": .string("For people"),
                                            "android_packages": .array([.string("org.example.bank")]),
                                            "ios_links": .array([.string("https://example.org/open/"), .string("https://example.org/start")]),
                                            "app_store": .string("123456789"), "play_store": .string("org.example.bank")])
    static let storeTarget: JSONValue = .object(["id": .string("app1b"), "name": .string("Example Bank Business"), "ios_links": .array([]), "app_store": .string("987654321")])
    
    static let app: JSONValue = .object(["id": .string("app1"), "name": .string("Example Bank"), "logo": .string(png), "background": .string("#0A1B2C"),
                                         "failed_ios": .string("Could not open"), "failed_android": .string("Could not open"), "missing": .string("Not installed"),
                                         "targets": .array([target])])
    static let appWithTwoTargets: JSONValue = .object(["id": .string("app2"), "name": .string("Other Bank"),
                                                       "failed_ios": .string("Could not open"),
                                                       "choose": .object(["title": .string("Which app?"), "message_ios": .string("There are two"), "switch": .string("Change")]),
                                                       "targets": .array([target, storeTarget])])
    
    /// 1 by 1 pixel.
    static let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    /// 1025 by 1 pixels, so one more than allowed.
    static let widePNG = "iVBORw0KGgoAAAANSUhEUgAABAEAAAABAQAAAACHt4qmAAAADElEQVR4nGNgGGgAAACCAAFf9ZslAAAAAElFTkSuQmCC"
}
