//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Schema shared by the `global.gua.card` message field and the card responses of the service.
nonisolated struct ServiceCardContent: Hashable, Codable, Sendable {
    struct Value: Hashable, Codable, Sendable {
        let label: String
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
        /// Renders a divider above the row.
        let isSeparated: Bool
    }
    
    static let maxRows = 6
    
    let title: String
    let caption: String?
    let value: Value?
    let status: Status?
    /// Percentage from 0 to 99.
    let progress: Int?
    let progressText: String?
    let rows: [Row]
    let note: String?
    
    /// Amounts that the plain text body of the message must contain.
    var amounts: [String] {
        (value.map { [$0.text] } ?? []) + rows.map(\.text)
    }
    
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
    /// Omits the label text after the " · " separator because the rows below the value repeat it.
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
    func tone(_ key: String) throws -> ServiceCardTone {
        try optionalText(key).flatMap(ServiceCardTone.init) ?? .neutral
    }
    
    func icon(_ key: String) throws -> ServiceCardIcon? {
        try optionalText(key).flatMap(ServiceCardIcon.init)
    }
}
