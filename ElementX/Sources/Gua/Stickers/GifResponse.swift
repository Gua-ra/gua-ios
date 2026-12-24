//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// The JSON of KLIPY's native API, which Gua's service answers in too.
nonisolated enum GifResponse {
    static func page(from data: Data, page: Int, provider: GifProviderInfo) -> Result<GifPage, GifProviderError> {
        guard let response = try? JSONDecoder().decode(PageResponse.self, from: data) else { return .failure(.decoding) }
        let items = response.data.data.compactMap { $0.value?.gifItem(from: provider) }
        return .success(GifPage(items: items, page: page, hasNext: response.data.hasNext ?? false))
    }
    
    static func categories(from data: Data, provider: GifProviderInfo) -> Result<[GifCategory], GifProviderError> {
        guard let response = try? JSONDecoder().decode(CategoriesResponse.self, from: data) else { return .failure(.decoding) }
        return .success(response.data.compactMap { $0.value?.gifCategory(from: provider) })
    }
    
    private struct PageResponse: Decodable {
        let data: Page
    }
    
    private struct Page: Decodable {
        let data: [Lossy<Item>]
        let hasNext: Bool?
        
        enum CodingKeys: String, CodingKey {
            case data
            case hasNext = "has_next"
        }
    }
    
    private struct CategoriesResponse: Decodable {
        let data: [Lossy<Category>]
    }
    
    /// Ads and anything unreadable decode to nothing instead of failing the whole answer.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        
        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
    
    private struct Category: Decodable {
        let id: String
        let title: String
        let cover: Lossy<Item>?
        
        func gifCategory(from provider: GifProviderInfo) -> GifCategory? {
            guard !id.isEmpty, !title.isEmpty else { return nil }
            return GifCategory(id: id, title: title, cover: cover?.value?.gifItem(from: provider))
        }
    }
    
    private struct Item: Decodable {
        let slug: String
        let title: String?
        let type: String
        let file: [String: Formats]
        
        func gifItem(from provider: GifProviderInfo) -> GifItem? {
            guard type == "gif" else { return nil }
            var renditions = [GifRendition.Name: GifRendition]()
            for (key, formats) in file {
                guard let name = GifRendition.Name(rawValue: key), let animated = formats.webp?.gifFile(from: provider) else { continue }
                renditions[name] = GifRendition(name: name, animated: animated, still: formats.jpg?.gifFile(from: provider))
            }
            guard !renditions.isEmpty else { return nil }
            return GifItem(id: slug, title: title ?? "", renditions: renditions)
        }
    }
    
    private struct Formats: Decodable {
        let webp: File?
        let jpg: File?
    }
    
    private struct File: Decodable {
        let url: URL
        let width: Int
        let height: Int
        let size: Int
        
        func gifFile(from provider: GifProviderInfo) -> GifFile? {
            provider.allows(url) ? GifFile(url: url, width: width, height: height, size: size) : nil
        }
    }
}
