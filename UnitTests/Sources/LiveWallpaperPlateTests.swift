//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Metal
import SwiftUI
import Testing

@Suite(.enabled(if: LiveWallpaperShader.device != nil, "The simulator has no Metal device, so the live wallpapers can't be drawn."))
final class LiveWallpaperPlateTests {
    private static let files = (light: "plate-test-light.webp", dark: "plate-test-dark.webp")
    
    private let conditions = LiveWallpaperConditions()
    private let decoder = PausedDecoder()
    private let windows = TestWindows()
    
    @Test
    func theRequestFollowsTheAppearanceAndTheLongerSide() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: false, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: true, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: true, size: .zero)
        
        try await waitUntil { decoder.requests.count == 2 }
        #expect(decoder.requests == [.init(file: "plate-test-light.webp", maxPixelSize: 1381), .init(file: "plate-test-dark.webp", maxPixelSize: 1381)])
    }
    
    @Test
    func anotherSizeKeepsThePictureUntilTheNewOneIsReady() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        let small = try await decoder.finish(0)
        try await waitUntil { plate.texture === small }
        
        plate.load(isDark: false, size: CGSize(width: 20, height: 40))
        #expect(plate.texture === small)
        let large = try await decoder.finish(1)
        try await waitUntil { plate.texture === large }
    }
    
    @Test
    func theOtherAppearancesPictureNeverShows() async throws {
        let plate = makePlate()
        let size = CGSize(width: 10, height: 20)
        plate.load(isDark: false, size: size)
        try await decoder.finish(0)
        try await waitUntil { plate.texture != nil }
        
        plate.load(isDark: true, size: size)
        #expect(plate.texture == nil)
        
        // Switched back before the dark picture was ready, which then arrives last.
        plate.load(isDark: false, size: size)
        let light = try await decoder.finish(2)
        try await waitUntil { plate.texture === light }
        try await decoder.finish(1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(plate.texture === light)
    }
    
    @Test
    func aReleasedPlateHoldsNothingWhenItsPictureArrives() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        try await waitUntil { decoder.requests.count == 1 }
        plate.release()
        try await decoder.finish(0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(plate.texture == nil)
    }
    
    @Test
    func replacedAndReleasedRequestsEndWithoutDecodingOrFailing() async throws {
        var decodedSizes: [Int] = []
        var endedCount = 0
        let plate = LiveWallpaperPlate(artwork: .silk, files: Self.files, conditions: conditions) { request in
            defer { endedCount += 1 }
            let texture = try await makeTestPlate(request.file, maxPixelSize: request.maxPixelSize)
            decodedSizes.append(request.maxPixelSize)
            return texture
        }
        
        for height in 20...25 {
            plate.load(isDark: false, size: CGSize(width: 10, height: height))
        }
        try await waitUntil { endedCount == 6 && plate.texture != nil }
        #expect(decodedSizes == [25])
        #expect(plate.texture?.height == 25)
        
        plate.load(isDark: true, size: CGSize(width: 10, height: 25))
        plate.release()
        try await waitUntil { endedCount == 7 }
        #expect(decodedSizes == [25])
        #expect(conditions.unavailableArtworks.isEmpty)
    }
    
    @Test
    func aPlateThatFailsKeepsItsArtworkStillInTheChatAndTheGallery() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        #expect(thumbnails.canAnimate(.silk))
        
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        try await decoder.fail(0)
        
        try await waitUntil { conditions.unavailableArtworks == [.silk] }
        #expect(plate.texture == nil)
        #expect(conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).motion == .still)
        #expect(!thumbnails.canAnimate(.silk))
        #expect(thumbnails.canAnimate(.ipe))
    }
    
    @Test
    func theChatShowsTheStillUntilThePlateIsReady() async throws {
        let chat = try showChat()
        let stillTime = try #require(ChatArtwork.ipe.stillTime.map(Float.init))
        
        try await waitUntil { decoder.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!chat.hasDrawnFrame)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame && chat.clock.time(at: CACurrentMediaTime()) > stillTime }
        
        chat.isDark = true
        #expect(!chat.hasDrawnFrame)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!chat.hasDrawnFrame)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == stillTime)
        try await decoder.finish(1)
        try await waitUntil { chat.hasDrawnFrame }
        
        chat.frame.size = CGSize(width: 300, height: 600)
        try await waitUntil { decoder.requests.count == 3 }
        #expect(chat.hasDrawnFrame)
    }
    
    @Test
    func theChatKeepsItsFrameAndClockWhileTheSystemPicturesBothAppearances() async throws {
        let chat = try showChat()
        let metalView = try #require(chat.subviews.first)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: chat.window?.windowScene)
        let held = chat.clock.time(at: CACurrentMediaTime())
        chat.isDark = true
        #expect(metalView.isHidden)
        chat.frame.size = CGSize(width: 300, height: 600)
        chat.layoutIfNeeded()
        chat.isDark = false
        #expect(!metalView.isHidden && metalView.alpha == 1)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == held)
        
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: chat.window?.windowScene)
        try await waitUntil { decoder.requests.count == 2 && chat.clock.time(at: CACurrentMediaTime()) > held }
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.light])
        #expect(chat.hasDrawnFrame)
    }
    
    @Test
    func theChatTakesAnAppearanceChangedInTheBackgroundOnceItIsBack() async throws {
        let chat = try showChat()
        let stillTime = try #require(ChatArtwork.ipe.stillTime.map(Float.init))
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame && chat.clock.time(at: CACurrentMediaTime()) > stillTime }
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: chat.window?.windowScene)
        chat.isDark = true
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: chat.window?.windowScene)
        #expect(!chat.hasDrawnFrame)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == stillTime)
        
        try await decoder.finish(1)
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.dark])
        try await waitUntil { chat.hasDrawnFrame && chat.subviews.first?.isHidden == false }
    }
    
    @Test
    func theStillTakesOverTheTiltOfAFrameHiddenInTheBackground() async throws {
        let parallax = WallpaperParallax()
        let chat = try showChat(parallax: parallax)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        parallax.apply(SIMD2(0.5, -0.5), movesStill: false)
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: chat.window?.windowScene)
        #expect(parallax.tilt == .zero)
        chat.isDark = true
        #expect(parallax.tilt == SIMD2(0.5, -0.5))
    }
    
    @Test
    func theChatFadesThroughTheStillWhereItsTimeRestarts() async throws {
        let parallax = WallpaperParallax()
        let chat = try showChat(parallax: parallax)
        let metalView = try #require(chat.subviews.first)
        chat.clock = LiveWallpaperClock(stillTime: LiveWallpaperClock.period - 0.9)
        try await decoder.finish(0)
        
        try await waitUntil { chat.hasDrawnFrame && metalView.alpha < 1 }
        // Only once the frame shows, so nothing but the fade can move the still.
        parallax.apply(SIMD2(0.5, -0.5), movesStill: false)
        #expect(parallax.tilt == .zero)
        try await waitUntil { parallax.tilt == SIMD2(0.5, -0.5) }
        try await waitUntil { metalView.alpha == 1 }
        #expect(chat.clock.time(at: CACurrentMediaTime()) < 60)
    }
    
    @Test
    func theChatShowsTheStillWhenAPlateFailsAfterTheFirstFrame() async throws {
        let chat = try showChat()
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        
        chat.frame.size = CGSize(width: 300, height: 600)
        try await decoder.fail(1)
        try await waitUntil { !conditions.unavailableArtworks.isEmpty }
        chat.policy = conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false)
        #expect(!chat.hasDrawnFrame && chat.subviews.first?.alpha == 0)
        // A frame that was still being drawn must not bring it back.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!chat.hasDrawnFrame)
    }
    
    @Test
    func aTileDecodesItsPlateAtItsOwnSizeAndDropsItWhenStopped() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        let plate = makePlate()
        let tile = LiveThumbnailUIView(artwork: .silk, thumbnails: thumbnails, plate: plate, pipelines: makePipelines())
        try show(tile, size: CGSize(width: 84, height: 149))
        
        try await waitUntil { decoder.requests.count == 1 }
        let layout = LiveWallpaperLayout(artwork: .silk, viewSize: tile.bounds.size, displayScale: tile.traitCollection.displayScale, resolution: 1)
        #expect(decoder.requests[0].maxPixelSize == Int(layout.drawableSize.height))
        try await Task.sleep(for: .milliseconds(200))
        #expect(tile.isStarting && tile.surface?.alpha == 0)
        
        try await decoder.finish(0)
        try await waitUntil { tile.surface?.alpha == 1 }
        
        tile.removeFromSuperview()
        #expect(plate.texture == nil)
    }
    
    @Test
    func aPausedTileResizedInTheOtherAppearanceKeepsItsOwnPlate() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        let tile = LiveThumbnailUIView(artwork: .silk, thumbnails: thumbnails, plate: makePlate(), pipelines: makePipelines())
        try show(tile, size: CGSize(width: 84, height: 149))
        try await decoder.finish(0)
        try await waitUntil { tile.surface?.alpha == 1 }
        
        thumbnails.policy = WallpaperMotionPolicy(isCovered: true)
        tile.isDark = true
        tile.frame.size = CGSize(width: 96, height: 170)
        tile.layoutIfNeeded()
        tile.isDark = false
        try await waitUntil { decoder.requests.count == 2 }
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.light])
        #expect(tile.isReady)
    }
    
    private func makePlate() -> LiveWallpaperPlate {
        LiveWallpaperPlate(artwork: .silk, files: Self.files, conditions: conditions, decode: decoder.decode)
    }
    
    private func makePipelines() -> LiveWallpaperPipelines {
        LiveWallpaperPipelines(conditions: conditions) { _ in try await makePlateTestPipeline() }
    }
    
    private func showChat(parallax: WallpaperParallax? = nil) throws -> ChatLiveWallpaperUIView {
        let chat = ChatLiveWallpaperUIView(artwork: .ipe, parallax: parallax, plate: makePlate(), pipelines: makePipelines())
        chat.policy = WallpaperMotionPolicy()
        try show(chat, size: CGSize(width: 200, height: 400))
        return chat
    }
    
    private func show(_ view: UIView, size: CGSize) throws {
        let controller = UIViewController()
        view.frame = CGRect(origin: CGPoint(x: 20, y: 100), size: size)
        controller.view.addSubview(view)
        try windows.show(controller)
    }
}

/// Decodes the real test plates, each only once the test asks for it.
private final class PausedDecoder {
    private(set) var requests: [LiveWallpaperPlate.Request] = []
    private var gates: [CheckedContinuation<Void, Error>] = []
    private var textures: [Int: MTLTexture] = [:]
    
    func decode(_ request: LiveWallpaperPlate.Request) async throws -> MTLTexture {
        let index = requests.count
        requests.append(request)
        try await withCheckedThrowingContinuation { gates.append($0) }
        // In its own task, as a decode that is already running doesn't end with its request.
        try await Task { textures[index] = try await makeTestPlate(request.file, maxPixelSize: request.maxPixelSize) }.value
        return try #require(textures[index])
    }
    
    @discardableResult
    func finish(_ index: Int) async throws -> MTLTexture? {
        try await waitUntil { self.gates.count > index }
        gates[index].resume()
        try await waitUntil { self.textures[index] != nil }
        return textures[index]
    }
    
    func fail(_ index: Int) async throws {
        try await waitUntil { self.gates.count > index }
        gates[index].resume(throwing: CancellationError())
    }
}
