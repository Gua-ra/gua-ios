//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

nonisolated struct GifFile: Hashable, Sendable {
    let url: URL
    let width: Int
    let height: Int
    let size: Int
}

nonisolated struct GifRendition: Hashable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case hd, md, sm, xs
    }
    
    let name: Name
    let animated: GifFile
    let still: GifFile?
}

/// What a GIF is sent as: the `hd` rendition up to 1.5 MB, otherwise the next one down.
nonisolated struct GifSendChoice: Hashable, Sendable {
    static let maxSendSize = 1_500_000
    static let defaultBody = "GIF"
    
    let body: String
    let rendition: GifRendition.Name
    let animated: GifFile
    let still: GifFile
    let credit: GifCredit?
    
    /// `nil` when the licence asks for none.
    var creditedBody: String? {
        credit.map { "\(body) (\($0.text))" }
    }
}

/// Who made a GIF whose licence asks for credit.
nonisolated struct GifCredit: Hashable, Sendable {
    let author: String
    let licence: String
    
    var text: String {
        "\(author), \(licence)"
    }
}

nonisolated struct GifItem: Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let renditions: [GifRendition.Name: GifRendition]
    var credit: GifCredit?
    
    var preview: GifRendition? {
        [.sm, .xs, .md, .hd].lazy.compactMap { renditions[$0] }.first
    }
    
    var sendChoice: GifSendChoice? {
        let candidates = GifRendition.Name.allCases.compactMap { renditions[$0] }.filter { $0.still != nil }
        let rendition = candidates.first { $0.name != .hd || $0.animated.size <= GifSendChoice.maxSendSize } ?? candidates.first
        guard let rendition, let still = rendition.still else { return nil }
        
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return GifSendChoice(body: title.isEmpty ? GifSendChoice.defaultBody : title,
                             rendition: rendition.name,
                             animated: rendition.animated,
                             still: still,
                             credit: credit)
    }
}

nonisolated struct GifPage: Hashable, Sendable {
    /// In the order the provider returned them, which is never changed.
    let items: [GifItem]
    let page: Int
    let hasNext: Bool
}

nonisolated struct GifCategory: Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let cover: GifItem?
}

nonisolated enum GifProviderError: Error {
    case unavailable
    case cancelled
    case disallowedURL
    case network(URLError)
    case server(status: Int)
    case tooLarge
    case decoding
}

// sourcery: AutoMockable
nonisolated protocol GifProvider: Sendable {
    var info: GifProviderInfo { get }
    
    /// Pages start at 1. Cancelling the calling task cancels the request.
    func search(_ query: String, page: Int) async -> Result<GifPage, GifProviderError>
    func trending(page: Int) async -> Result<GifPage, GifProviderError>
    /// Empty when the provider has none.
    func categories() async -> Result<[GifCategory], GifProviderError>
    func category(id: String, page: Int) async -> Result<GifPage, GifProviderError>
    /// In the order asked, without the ones that no longer exist.
    func items(ids: [String]) async -> Result<[GifItem], GifProviderError>
    func data(from url: URL) async -> Result<Data, GifProviderError>
}

nonisolated extension GifProvider {
    var id: String {
        info.id
    }
}
