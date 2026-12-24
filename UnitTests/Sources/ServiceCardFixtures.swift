//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

/// The shared cases under `UnitTests/Resources` are the contract for `global.gua.card`, and stay the same in every Gua client.
nonisolated struct ServiceCardFixtures: Decodable {
    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let card: Bool
        let content: JSONValue
        
        var testDescription: String {
            name
        }
    }
    
    struct Approval: Decodable {
        let sender: String
        let service: String
        let room: String
        let entry: String
        let entryAnyRoom: String
        
        private enum CodingKeys: String, CodingKey {
            case sender, service, room, entry, entryAnyRoom = "entry_any_room"
        }
    }
    
    struct Texts: Decodable {
        let refused: [String]
        let accepted: [String]
    }
    
    let cases: [Case]
    let approval: Approval
    
    static let shared: ServiceCardFixtures = load("gua-cards")
    static let texts: Texts = load("gua-card-texts")
    
    static func content(_ name: String) -> JSONValue {
        guard let fixture = shared.cases.first(where: { $0.name == name }) else {
            fatalError("There is no shared case named \(name).")
        }
        return fixture.content
    }
    
    static func eventJSON(_ content: JSONValue) -> String {
        JSONValue.object(["type": .string("m.room.message"), "event_id": .string("$event"), "content": content]).jsonString
    }
    
    /// The replacement of an earlier message, whose fallback content differs from the new one.
    static func editJSON(newContent: JSONValue, fallback: JSONValue) -> String {
        var content = fallback.objectValue ?? [:]
        content["m.new_content"] = newContent
        content["m.relates_to"] = .object(["rel_type": .string("m.replace"), "event_id": .string("$original")])
        return eventJSON(.object(content))
    }
    
    private final class BundleToken { }
    
    private static func load<Value: Decodable>(_ name: String) -> Value {
        guard let url = Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Value.self, from: data) else {
            fatalError("The shared cases in \(name).json are missing or unreadable.")
        }
        return value
    }
}

nonisolated extension JSONValue {
    /// A copy with one field changed at a path, or removed for a nil value.
    func setting(_ path: String..., to value: JSONValue?) -> JSONValue {
        setting(path[...], to: value)
    }
    
    private func setting(_ path: ArraySlice<String>, to value: JSONValue?) -> JSONValue {
        guard let key = path.first else { return value ?? .null }
        var object = objectValue ?? [:]
        object[key] = path.count == 1 ? value : (object[key] ?? .object([:])).setting(path.dropFirst(), to: value)
        return .object(object)
    }
}
