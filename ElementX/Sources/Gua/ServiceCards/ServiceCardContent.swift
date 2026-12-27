//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// What a card shows: the same fields in a message and in an answer of the service.
nonisolated struct ServiceCardContent: Hashable, Codable, Sendable {
    struct Value: Hashable, Codable, Sendable {
        let label: String
        /// Drawn small before the amount, such as a currency sign.
        let prefix: String?
        let text: String
        let detail: String?
    }
    
    struct Status: Hashable, Codable, Sendable {
        let tone: ServiceCardTone
        let text: String
        let icon: ServiceCardIcon?
    }
    
    struct Row: Hashable, Codable, Sendable {
        let label: String
        let text: String
        let detail: String?
        let tone: ServiceCardTone
        /// Drawn apart from the rows above it.
        let isSeparated: Bool
    }
    
    static let maxRows = 6
    
    let title: String
    let caption: String?
    let value: Value?
    let status: Status?
    /// 0 to 99.
    let progress: Int?
    let progressText: String?
    let rows: [Row]
    let note: String?
    
    /// Every amount, each of which a message has to repeat in its plain text.
    var amounts: [String] {
        (value.map { [$0.text] } ?? []) + rows.map(\.text)
    }
    
    /// The amounts as they were, once nobody can ask about them any more, and nothing that may have changed since.
    var outdated: Self {
        Self(title: title,
             caption: nil,
             value: nil,
             status: nil,
             progress: nil,
             progressText: nil,
             rows: (value.map { [Row($0)] } ?? []) + rows,
             note: nil)
    }
}

nonisolated enum ServiceCardTone: String, Codable, Sendable {
    case neutral, attention, progress, positive
}

nonisolated enum ServiceCardIcon: String, Codable, Sendable {
    case bell, receipt, check, info
}

nonisolated extension ServiceCardContent {
    init(_ object: ServiceCardObject) throws {
        title = try object.text("title", max: ServiceCardText.MaxLength.title)
        caption = try object.optionalText("caption")
        value = try object.object("value").map(Value.init)
        status = try object.object("status").map(Status.init)
        progress = try object.integer("progress").map { progress in
            guard (0...99).contains(progress) else {
                throw ServiceCardFormatError(field: "progress")
            }
            return Int(progress)
        }
        progressText = try object.optionalText("progress_text")
        rows = try object.objects("rows").map(Row.init)
        note = try object.optionalText("note")
        
        guard rows.count <= Self.maxRows else {
            throw ServiceCardFormatError(field: "rows")
        }
    }
}

private nonisolated extension ServiceCardContent.Value {
    init(_ object: ServiceCardObject) throws {
        label = try object.text("label", max: ServiceCardText.MaxLength.label)
        prefix = try object.optionalText("prefix")
        text = try object.text("text", max: ServiceCardText.MaxLength.amount)
        detail = try object.optionalText("detail")
    }
}

private nonisolated extension ServiceCardContent.Status {
    init(_ object: ServiceCardObject) throws {
        tone = try object.tone("tone")
        text = try object.text("text")
        icon = try object.icon("icon")
    }
}

private nonisolated extension ServiceCardContent.Row {
    /// What the amount is for stands after a dot in the label, and the rows below say so again.
    init(_ value: ServiceCardContent.Value) {
        label = value.label.components(separatedBy: " · ")[0]
        text = [value.prefix, value.text].compactMap(\.self).joined(separator: "\u{00A0}")
        detail = value.detail
        tone = .neutral
        isSeparated = false
    }
    
    init(_ object: ServiceCardObject) throws {
        label = try object.text("label", max: ServiceCardText.MaxLength.label)
        text = try object.text("text", max: ServiceCardText.MaxLength.amount)
        detail = try object.optionalText("detail")
        tone = try object.tone("tone")
        isSeparated = try object.bool("separated") ?? false
    }
}

nonisolated extension ServiceCardObject {
    /// A tone this version does not know is neutral.
    func tone(_ key: String) throws -> ServiceCardTone {
        try optionalText(key).flatMap(ServiceCardTone.init) ?? .neutral
    }
    
    /// An icon this version does not know is left out.
    func icon(_ key: String) throws -> ServiceCardIcon? {
        try optionalText(key).flatMap(ServiceCardIcon.init)
    }
}
