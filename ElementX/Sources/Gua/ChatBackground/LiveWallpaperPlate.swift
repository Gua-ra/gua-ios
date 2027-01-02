//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Metal

/// The painted picture an artwork's shader moves, held by one live view for its appearance and render size.
final class LiveWallpaperPlate {
    struct Request: Equatable {
        let file: String
        let maxPixelSize: Int
    }
    
    /// Nil while the view must show its still.
    private(set) var texture: MTLTexture?
    var onLoad: (() -> Void)?
    
    private let artwork: ChatArtwork
    private let files: (light: String, dark: String)
    private let conditions: LiveWallpaperConditions
    private let decode: @MainActor (Request) async throws -> MTLTexture
    private var request: Request?
    private var loadTask: Task<Void, Never>?
    
    init(artwork: ChatArtwork,
         files: (light: String, dark: String),
         conditions: LiveWallpaperConditions = .shared,
         decode: @escaping @MainActor (Request) async throws -> MTLTexture = LiveWallpaperPlate.decode) {
        self.artwork = artwork
        self.files = files
        self.conditions = conditions
        self.decode = decode
    }
    
    convenience init?(artwork: ChatArtwork) {
        guard let files = artwork.plateFileNames else { return nil }
        self.init(artwork: artwork, files: files)
    }
    
    /// Another size keeps the old picture until the new one is ready; the other appearance's picture never shows.
    func load(isDark: Bool, size: CGSize) {
        let request = Request(file: isDark ? files.dark : files.light, maxPixelSize: Int(max(size.width, size.height)))
        guard request != self.request, request.maxPixelSize > 0 else { return }
        if request.file != self.request?.file {
            texture = nil
        }
        self.request = request
        
        loadTask?.cancel()
        loadTask = Task { [weak self, artwork, conditions, decode] in
            do {
                let texture = try await decode(request)
                guard let self, request == self.request else { return }
                self.texture = texture
                onLoad?()
            } catch {
                guard !Task.isCancelled else { return }
                MXLog.error("The live wallpaper \(artwork.id) shows its still: \(error)")
                conditions.reportUnavailable(artwork)
            }
        }
    }
    
    func release() {
        loadTask?.cancel()
        request = nil
        texture = nil
    }
    
    private static func decode(_ request: Request) async throws -> MTLTexture {
        guard let device = LiveWallpaperShader.device, let url = ChatArtworkLoader.url(for: request.file) else {
            throw LiveWallpaperShader.Failure.unreadablePlate(request.file)
        }
        return try await LiveWallpaperShader.makePlate(from: url, maxPixelSize: request.maxPixelSize, device: device)
    }
}
